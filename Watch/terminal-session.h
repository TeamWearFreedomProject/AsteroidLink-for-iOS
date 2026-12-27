/* Local, opt-in PTY for the enrolled BLE peer. Never exports a root shell.
 * Included by asteroidlinkd after monotonic_sec(); no network listener. */
#include <sys/stat.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <pwd.h>
#include <grp.h>
#include <dirent.h>
#include <termios.h>

#ifndef TERMINAL_FLAG
#define TERMINAL_FLAG "/opt/asteroidlink-auto/terminal-enabled"
#endif
static int term_fd=-1;
static pid_t term_pid=-1;
static time_t term_until;
static uint8_t term_input[4096];
static size_t term_input_len;
static bool term_failed;

static bool terminal_allowed(void) {
    struct stat st;
    return lstat(TERMINAL_FLAG,&st)==0 && S_ISREG(st.st_mode) &&
           st.st_uid==0 && (st.st_mode&077)==0;
}
static void terminal_stop(void) {
    term_until=0; term_input_len=0;
    if(term_fd>=0) { close(term_fd); term_fd=-1; }
    if(term_pid>0) {
        /* Child remains unreaped until tick, so its process-group ID cannot
         * be reused here. Kill shell plus processes in this group. */
        (void)kill(-term_pid,SIGHUP);
        (void)kill(term_pid,SIGHUP);
        (void)kill(-term_pid,SIGKILL);
        (void)kill(term_pid,SIGKILL);
    }
}
static void terminal_tick(void) {
    if(term_fd>=0) {
        time_t now=monotonic_sec();
        if(now<=0 || now>=term_until || !terminal_allowed()) terminal_stop();
        else if(term_input_len) {
            ssize_t n=write(term_fd,term_input,term_input_len);
            if(n>0) {
                memmove(term_input,term_input+n,term_input_len-(size_t)n);
                term_input_len-=(size_t)n;
            } else if(n<0&&errno!=EAGAIN&&errno!=EWOULDBLOCK&&errno!=EINTR) terminal_stop();
        }
    }
    if(term_fd<0&&term_pid>0) {
        pid_t r=waitpid(term_pid,NULL,WNOHANG);
        if(r==term_pid||(r<0&&errno==ECHILD)) term_pid=-1;
    }
}
static bool terminal_start(void) {
    terminal_tick();
    if(!terminal_allowed()||term_fd>=0||term_pid>0) return false;
    struct passwd *pw=getpwnam("ceres");
    if(!pw||pw->pw_uid!=1000||pw->pw_gid!=1000) return false;
    time_t now=monotonic_sec();
    if(now<=0) return false;
    int fd=posix_openpt(O_RDWR|O_NOCTTY|O_NONBLOCK|O_CLOEXEC);
    if(fd<0) return false;
    if(grantpt(fd)<0||unlockpt(fd)<0) { close(fd); return false; }
    char *name=ptsname(fd), slave[128];
    if(!name||strlen(name)>=sizeof(slave)) { close(fd); return false; }
    strcpy(slave,name);
    int s=open(slave,O_RDWR|O_NOCTTY|O_CLOEXEC);
    if(s<0) { close(fd); return false; }
    pid_t parent=getpid();
    pid_t p=fork();
    if(p==0) {
        signal(SIGTERM,SIG_DFL); signal(SIGINT,SIG_DFL); signal(SIGHUP,SIG_DFL);
        close(fd);
        if(setsid()<0) _exit(126);
        if(ioctl(s,TIOCSCTTY,0)<0) _exit(126);
        struct winsize size={.ws_row=24,.ws_col=80};
        (void)ioctl(s,TIOCSWINSZ,&size);
        if(dup2(s,0)<0||dup2(s,1)<0||dup2(s,2)<0) _exit(126);
        /* Do not expose inherited daemon/listener/DBus descriptors. */
        DIR *d=opendir("/proc/self/fd");
        if(!d) _exit(126);
        int keep=dirfd(d); struct dirent *e;
        while((e=readdir(d))) {
            char *end=NULL; long v=strtol(e->d_name,&end,10);
            if(end&&!*end&&v>=3&&v<=2147483647L&&v!=keep) (void)close((int)v);
        }
        closedir(d);
        if(setgroups(0,NULL)<0||setgid(1000)<0||setuid(1000)<0||
           getuid()!=1000||geteuid()!=1000||getgid()!=1000||getegid()!=1000||
           prctl(PR_SET_NO_NEW_PRIVS,1,0,0,0)<0||
           prctl(PR_SET_PDEATHSIG,SIGHUP,0,0,0)<0||getppid()!=parent||
           chdir("/home/ceres")<0) _exit(126);
        umask(077);
        char *const args[]={"/bin/sh","-i",NULL};
        char *const env[]={"HOME=/home/ceres","USER=ceres","LOGNAME=ceres",
            "SHELL=/bin/sh","TERM=dumb","PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/bin",NULL};
        execve(args[0],args,env);
        _exit(127);
    }
    close(s);
    if(p<0) { close(fd); return false; }
    term_fd=fd; term_pid=p; term_until=now+20; term_failed=false;
    term_input_len=0; puts("Terminal: ceres session opened");
    return true;
}
static bool terminal_write(const uint8_t *bytes,size_t n) {
    terminal_tick();
    if(term_fd<0||!n||n>244||n>sizeof(term_input)-term_input_len) return false;
    memcpy(term_input+term_input_len,bytes,n); term_input_len+=n;
    return true;
}
/* Status prefix: 0 stopped, 1 active, 2 disabled locally, 3 start failed.
 * Read responses only: no broadcast notifications for terminal output. */
static size_t terminal_read(uint8_t *buf,size_t cap) {
    terminal_tick();
    buf[0]=!terminal_allowed()?2:(term_fd>=0?1:(term_failed?3:0));
    if(buf[0]!=1||cap<2) return 1;
    time_t now=monotonic_sec();
    if(now<=0) { terminal_stop(); buf[0]=0; return 1; }
    term_until=now+20;
    ssize_t n=read(term_fd,buf+1,cap-1);
    if(n>0) return (size_t)n+1;
    if(n==0||(n<0&&errno!=EAGAIN&&errno!=EWOULDBLOCK&&errno!=EINTR)) {
        terminal_stop(); buf[0]=0;
    }
    return 1;
}
