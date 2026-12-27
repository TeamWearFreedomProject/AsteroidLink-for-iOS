/* Native NetBridge SOCKS5 + HTTP/HTTPS proxy (one client, explicit hostname allowlist).
 * Loopback only. Optional managed mode delegates isolated test routes to a fixed script. */
#define _GNU_SOURCE
#define _POSIX_C_SOURCE 200809L
#include <dbus/dbus.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>
#include <stdbool.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <strings.h>
#include <ctype.h>
#include <sys/wait.h>

#define ROOT "/org/asteroidlink"
#define SVC ROOT "/service0"
#define NTF SVC "/char0"
#define WRT SVC "/char1"
#define WIDE SVC "/char2"
#define GATT_TUN_CONTROL_PATH SVC "/char3"
#define TERM_CHAR SVC "/char4"
#define TUN_READY "/run/asteroidlink/tun-ready"
#define GI "org.bluez.GattCharacteristic1"
#define SI "org.bluez.GattService1"
#define PI "org.freedesktop.DBus.Properties"
#define OI "org.freedesktop.DBus.ObjectManager"
#define UUID "6DAF51E0-BE17-4A9F-A02D-11771829000"
static DBusConnection *bus;
static char owner[128];
static volatile sig_atomic_t quit;
static bool subscribed, registered, managed;
static unsigned notify_chunk=20;
static char peer_path[96];
static pid_t tun_pid=-1;
static bool tun_stopping, tun_failed;
static time_t lease_until, stop_deadline;
static void end_client(bool inform);
static time_t monotonic_sec(void) {
    struct timespec t;
    return clock_gettime(CLOCK_MONOTONIC,&t)==0?t.tv_sec:0;
}
#include "terminal-session.h"
static void stop_tun(void) {
    lease_until=0;
    end_client(true);
    if(tun_pid>0&&!tun_stopping) {
        tun_stopping=true;
        stop_deadline=monotonic_sec()+8;
        (void)kill(tun_pid,SIGTERM);
    }
}
static void service_tun(void) {
    if(!managed) return;
    if(tun_pid>0) {
        int status=0;
        pid_t p=waitpid(tun_pid,&status,WNOHANG);
        if(p==tun_pid || (p<0&&errno==ECHILD)) {
            tun_failed=!tun_stopping;
            tun_pid=-1; tun_stopping=false; stop_deadline=0;
            if(tun_failed) quit=1; /* systemd cleans any remaining descendants */
            (void)unlink(TUN_READY);
            end_client(true);
            puts("Auto NetBridge: TUN child exited");
        }
    }
    time_t now=monotonic_sec();
    if(tun_pid>0 && tun_stopping && (now<=0 || now>=stop_deadline)) {
        (void)kill(tun_pid,SIGKILL); quit=1; /* restart unit, clear cgroup */
    }
    if(lease_until && (now<=0 || now>=lease_until)) {
        puts("Auto NetBridge: lease expired"); stop_tun();
    }
}
static bool start_tun(void) {
    if(tun_stopping) return false;
    time_t now=monotonic_sec();
    if(now<=0) { stop_tun(); return false; }
    lease_until=now+35;
    if(tun_pid>0) return true;
    (void)unlink(TUN_READY);
    tun_failed=false;
    sigset_t block,previous;
    sigemptyset(&block); sigaddset(&block,SIGTERM); sigaddset(&block,SIGINT);
    if(sigprocmask(SIG_BLOCK,&block,&previous)<0) { tun_failed=true; lease_until=0; return false; }
    pid_t p=fork();
    if(p==0) {
        struct sigaction sa={0}; sa.sa_handler=SIG_DFL; sigemptyset(&sa.sa_mask);
        (void)sigaction(SIGTERM,&sa,NULL); (void)sigaction(SIGINT,&sa,NULL);
        (void)sigprocmask(SIG_SETMASK,&previous,NULL);
        execl("/bin/sh","sh","/opt/asteroidlink-auto/tun-session.sh",(char*)NULL);
        _exit(127);
    }
    (void)sigprocmask(SIG_SETMASK,&previous,NULL);
    if(p<0) { tun_failed=true; lease_until=0; return false; }
    tun_pid=p; puts("Auto NetBridge: TUN starting"); return true;
}
static uint8_t tun_state(void) {
    if(tun_stopping) return 4;
    if(tun_pid>0) return access(TUN_READY,F_OK)==0?2:1;
    return tun_failed?3:0;
}
static bool peer_option(DBusMessageIter *options) {
    if(dbus_message_iter_get_arg_type(options)!=DBUS_TYPE_ARRAY) return false;
    DBusMessageIter ar; dbus_message_iter_recurse(options,&ar);
    bool matched=false; dbus_uint16_t mtu=0;
    while(dbus_message_iter_get_arg_type(&ar)==DBUS_TYPE_DICT_ENTRY) {
        DBusMessageIter entry,var; dbus_message_iter_recurse(&ar,&entry);
        if(dbus_message_iter_get_arg_type(&entry)!=DBUS_TYPE_STRING) return false;
        const char *key=NULL; dbus_message_iter_get_basic(&entry,&key);
        if(!dbus_message_iter_next(&entry)||dbus_message_iter_get_arg_type(&entry)!=DBUS_TYPE_VARIANT) return false;
        dbus_message_iter_recurse(&entry,&var);
        if(key&&!strcmp(key,"device")) {
            const char *path=NULL;
            if(dbus_message_iter_get_arg_type(&var)!=DBUS_TYPE_OBJECT_PATH) return false;
            dbus_message_iter_get_basic(&var,&path);
            matched=path&&!strcmp(path,peer_path);
        } else if(key&&!strcmp(key,"mtu")&&dbus_message_iter_get_arg_type(&var)==DBUS_TYPE_UINT16) {
            dbus_message_iter_get_basic(&var,&mtu);
        }
        dbus_message_iter_next(&ar);
    }
    if(matched && mtu>=23) {
        unsigned size=(unsigned)mtu-3;
        if(size>244) size=244;
        if(size!=notify_chunk) { notify_chunk=size; printf("Managed ATT MTU=%u, notify chunk=%u bytes\n",(unsigned)mtu,notify_chunk); }
    }
    return matched;
}
static bool zero_offset(DBusMessageIter *options) {
    DBusMessageIter ar; dbus_message_iter_recurse(options,&ar);
    while(dbus_message_iter_get_arg_type(&ar)==DBUS_TYPE_DICT_ENTRY) {
        DBusMessageIter e,v; dbus_message_iter_recurse(&ar,&e);
        const char *key=NULL; dbus_message_iter_get_basic(&e,&key);
        if(key&&!strcmp(key,"offset")) {
            if(!dbus_message_iter_next(&e)||dbus_message_iter_get_arg_type(&e)!=DBUS_TYPE_VARIANT) return false;
            dbus_message_iter_recurse(&e,&v);
            if(dbus_message_iter_get_arg_type(&v)!=DBUS_TYPE_UINT16) return false;
            dbus_uint16_t offset=0; dbus_message_iter_get_basic(&v,&offset);
            if(offset) return false;
        }
        dbus_message_iter_next(&ar);
    }
    return true;
}
static bool set_peer(const char *mac) {
    if(strlen(mac)!=17) return false;
    char normalized[18];
    for(size_t i=0;i<17;i++) {
        if(i%3==2) { if(mac[i]!=':') return false; normalized[i]='_'; }
        else { if(!isxdigit((unsigned char)mac[i])) return false; normalized[i]=(char)toupper((unsigned char)mac[i]); }
    }
    normalized[17]=0;
    (void)snprintf(peer_path,sizeof(peer_path),"/org/bluez/hci0/dev_%s",normalized);
    return true;
}
static uint16_t sid=0;
static uint8_t rx[1024];
static size_t used;
static uint8_t tx[8192];
static size_t txlen;
static struct timespec next_tx;
static int listener=-1, http_listener=-1, client=-1;
enum phase { GREETING, REQUEST, HTTP_HEADERS, WAIT_OPEN, RELAY, DRAIN };
enum protocol { SOCKS, HTTP_PENDING, HTTP_CONNECT, HTTP_FETCH };
static enum protocol protocol;
static enum phase phase;
static uint8_t input[4096], output[32768];
static size_t inlen, outlen;
static time_t deadline;
static const char *allowed="example.com";
static const char *const managed_hosts[]={"example.com","speed.cloudflare.com","release.asteroidos.org","bin.entware.net"};
static unsigned long up, down;
static void on_signal(int s) { (void)s; quit=1; }
static void must(dbus_bool_t ok) { if (!ok) { fputs("D-Bus allocation failed\n", stderr); exit(1); } }
static void open_c(DBusMessageIter *i, int type, const char *sig, DBusMessageIter *o) { must(dbus_message_iter_open_container(i,type,sig,o)); }
static void close_c(DBusMessageIter *i, DBusMessageIter *o) { must(dbus_message_iter_close_container(i,o)); }
static void str(DBusMessageIter *i, int type, const char *s) { must(dbus_message_iter_append_basic(i,type,&s)); }
static void begin_prop(DBusMessageIter *a, const char *key, const char *sig, DBusMessageIter *e, DBusMessageIter *v) {
    open_c(a,DBUS_TYPE_DICT_ENTRY,NULL,e); str(e,DBUS_TYPE_STRING,key); open_c(e,DBUS_TYPE_VARIANT,sig,v);
}
static void end_prop(DBusMessageIter *a, DBusMessageIter *e, DBusMessageIter *v) { close_c(e,v); close_c(a,e); }
static void prop_s(DBusMessageIter *a,const char *key,int type,const char *s) {
    DBusMessageIter e,v; begin_prop(a,key,type==DBUS_TYPE_OBJECT_PATH?"o":"s",&e,&v); str(&v,type,s); end_prop(a,&e,&v);
}
static void prop_b(DBusMessageIter *a,const char *key,dbus_bool_t b) {
    DBusMessageIter e,v; begin_prop(a,key,"b",&e,&v); must(dbus_message_iter_append_basic(&v,DBUS_TYPE_BOOLEAN,&b)); end_prop(a,&e,&v);
}
static void prop_flags(DBusMessageIter *a,bool notify) {
    DBusMessageIter e,v,ar; begin_prop(a,"Flags","as",&e,&v);
    open_c(&v,DBUS_TYPE_ARRAY,"s",&ar); str(&ar,DBUS_TYPE_STRING,notify?"notify":"write");
    str(&ar,DBUS_TYPE_STRING,notify?"encrypt-notify":"encrypt-write");
    close_c(&v,&ar); end_prop(a,&e,&v);
}
static void control_flags(DBusMessageIter *a) {
    DBusMessageIter e,v,ar; begin_prop(a,"Flags","as",&e,&v);
    open_c(&v,DBUS_TYPE_ARRAY,"s",&ar);
    str(&ar,DBUS_TYPE_STRING,"read"); str(&ar,DBUS_TYPE_STRING,"write");
    str(&ar,DBUS_TYPE_STRING,"encrypt-read"); str(&ar,DBUS_TYPE_STRING,"encrypt-write");
    close_c(&v,&ar); end_prop(a,&e,&v);
}
static void properties(DBusMessageIter *a,const char *path) {
    if (!strcmp(path,SVC)) { prop_s(a,"UUID",DBUS_TYPE_STRING,UUID "1"); prop_b(a,"Primary",TRUE); }
    else if(!strcmp(path,GATT_TUN_CONTROL_PATH)||!strcmp(path,TERM_CHAR)) {
        prop_s(a,"UUID",DBUS_TYPE_STRING,!strcmp(path,TERM_CHAR)?UUID "6":UUID "5");
        prop_s(a,"Service",DBUS_TYPE_OBJECT_PATH,SVC); control_flags(a); prop_b(a,"Notifying",FALSE);
    } else {
        bool notify=!strcmp(path,NTF);
        prop_s(a,"UUID",DBUS_TYPE_STRING,notify?UUID "2":(!strcmp(path,WIDE)?UUID "4":UUID "3"));
        prop_s(a,"Service",DBUS_TYPE_OBJECT_PATH,SVC);
        prop_flags(a,notify); prop_b(a,"Notifying",notify&&subscribed);
    }
}
static void object(DBusMessageIter *a,const char *path,const char *iface) {
    DBusMessageIter e,ifs,entry,p;
    open_c(a,DBUS_TYPE_DICT_ENTRY,NULL,&e); str(&e,DBUS_TYPE_OBJECT_PATH,path);
    open_c(&e,DBUS_TYPE_ARRAY,"{sa{sv}}",&ifs);
    open_c(&ifs,DBUS_TYPE_DICT_ENTRY,NULL,&entry); str(&entry,DBUS_TYPE_STRING,iface);
    open_c(&entry,DBUS_TYPE_ARRAY,"{sv}",&p); properties(&p,path); close_c(&entry,&p);
    close_c(&ifs,&entry); close_c(&e,&ifs); close_c(a,&e);
}
static void send_msg(DBusMessage *m) { if (!m) exit(1); must(dbus_connection_send(bus,m,NULL)); dbus_message_unref(m); }
static void signal_value(const uint8_t *data,int n) {
    DBusMessage *m=dbus_message_new_signal(NTF,PI,"PropertiesChanged"); if(!m) exit(1);
    DBusMessageIter i,a,e,v,bytes,empty; dbus_message_iter_init_append(m,&i); str(&i,DBUS_TYPE_STRING,GI);
    open_c(&i,DBUS_TYPE_ARRAY,"{sv}",&a);
    if(data) {
        begin_prop(&a,"Value","ay",&e,&v); open_c(&v,DBUS_TYPE_ARRAY,"y",&bytes);
        must(dbus_message_iter_append_fixed_array(&bytes,DBUS_TYPE_BYTE,&data,n)); close_c(&v,&bytes); end_prop(&a,&e,&v);
    } else prop_b(&a,"Notifying",subscribed);
    close_c(&i,&a); open_c(&i,DBUS_TYPE_ARRAY,"s",&empty); close_c(&i,&empty); send_msg(m);
}
static bool frame(uint8_t kind,const uint8_t *data,size_t n) {
    if(!subscribed || n>512 || n+5>sizeof(tx)-txlen) return false;
    size_t body=n+3;
    uint8_t *buf=tx+txlen;
    buf[0]=(uint8_t)(body>>8); buf[1]=(uint8_t)body; buf[2]=kind; buf[3]=(uint8_t)(sid>>8); buf[4]=(uint8_t)sid;
    if(n) memcpy(buf+5,data,n);
    txlen+=n+5;
    printf("BLE TX frame kind=%u stream=%u payload=%zu queued=%zu\n",(unsigned)kind,(unsigned)sid,n,txlen);
    return true;
}
static void flush_tx(void) {
    if(!subscribed || !txlen) return;
    struct timespec now;
    if(clock_gettime(CLOCK_MONOTONIC,&now)!=0) return;
    if(now.tv_sec<next_tx.tv_sec || (now.tv_sec==next_tx.tv_sec&&now.tv_nsec<next_tx.tv_nsec)) return;
    size_t cap=managed?notify_chunk:20;
    size_t n=txlen>cap?cap:txlen;
    signal_value(tx,(int)n);
    memmove(tx,tx+n,txlen-n); txlen-=n;
    next_tx=now;
    next_tx.tv_nsec+=20000000L;
    if(next_tx.tv_nsec>=1000000000L) { next_tx.tv_nsec-=1000000000L; next_tx.tv_sec++; }
}
static void end_client(bool inform) {
    if(client<0) return;
    if(inform && (phase==WAIT_OPEN || phase==RELAY)) {
        puts("Local end: enqueue TCP CLOSE");
        if(!frame(4,NULL,0)) { puts("Cannot queue CLOSE"); txlen=0; }
    } else txlen=0;
    close(client); client=-1;
    printf("Proxy session ended: up=%lu down=%lu bytes\n",up,down);
    inlen=outlen=0; phase=GREETING;
}
static bool queue_bytes(const uint8_t *p,size_t n) {
    if(n>sizeof(output)-outlen) { puts("Output queue full"); end_client(true); return false; }
    if(n) memcpy(output+outlen,p,n);
    outlen+=n; return true;
}
static void reply_socks(uint8_t result) {
    uint8_t r[10]={5,result,0,1,0,0,0,0,0,0};
    if(queue_bytes(r,sizeof(r)) && result) { phase=DRAIN; deadline=time(NULL)+5; }
}
static void reply_http(unsigned code) {
    const char *r;
    if(code==200) r="HTTP/1.1 200 Connection Established\r\n\r\n";
    else if(code==403) r="HTTP/1.1 403 Forbidden\r\nConnection: close\r\nContent-Length: 0\r\n\r\n";
    else if(code==400) r="HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n";
    else r="HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\nContent-Length: 0\r\n\r\n";
    if(queue_bytes((const uint8_t*)r,strlen(r))&&code!=200) { phase=DRAIN; deadline=time(NULL)+5; }
}
static void reply_open(uint8_t result) {
    if(protocol==SOCKS) reply_socks(result);
    else if(result) reply_http(502);
    else if(protocol==HTTP_CONNECT) reply_http(200);
    /* HTTP_FETCH returns the origin's own HTTP response, not a synthetic 200. */
}
static void inbound(uint8_t kind,unsigned stream,const uint8_t *p,size_t n) {
    printf("BLE RX frame kind=%u stream=%u payload=%zu\n",(unsigned)kind,stream,n);
    if(client<0 || stream!=sid) { puts("Ignoring stale stream frame"); return; }
    if(kind==2 && phase==WAIT_OPEN) {
        puts("OPEN_OK: iPhone TCP connected"); phase=RELAY; deadline=time(NULL)+90; reply_open(0);
    } else if(kind==3 && phase==RELAY) {
        if(queue_bytes(p,n)) { down+=(unsigned long)n; deadline=time(NULL)+90; }
    } else if(kind==4 && phase==WAIT_OPEN) {
        puts("Remote TCP CLOSE before OPEN_OK");
        reply_open(5);
    } else if(kind==4 && phase==RELAY) {
        puts("Remote TCP CLOSE: draining local output");
        phase=DRAIN; deadline=time(NULL)+5;
    } else if(kind==5 && phase==WAIT_OPEN) {
        puts("OPEN_FAIL from iPhone"); reply_open(5);
    }
}
static void consume(size_t n) { memmove(input,input+n,inlen-n); inlen-=n; }
static bool valid_host(const char *h) {
    size_t n=strlen(h);
    if(n<3 || n>250 || !strchr(h,'.') || h[0]=='.' || h[n-1]=='.') return false;
    for(size_t i=0;i<n;i++) {
        char c=h[i];
        if(!((c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||c=='.'||c=='-')) return false;
    }
    return true;
}
static void open_destination(const char *host,unsigned port) {
    size_t hn=strlen(host);
    uint8_t payload[252]; payload[0]=(uint8_t)(port>>8); payload[1]=(uint8_t)port;
    memcpy(payload+2,host,hn);
    if(++sid==0) ++sid;
    printf("Opening %s:%u through iPhone (stream %u)\n",host,port,(unsigned)sid);
    phase=WAIT_OPEN; deadline=time(NULL)+30;
    if(!frame(1,payload,hn+2)) { puts("OPEN queue unavailable"); reply_open(1); }
}
/* Only these exact destinations may be opened, not arbitrary IP addresses. */
static bool host_allowed(const char *host) {
    if(!managed) return !strcasecmp(host,allowed);
    for(size_t i=0;i<sizeof(managed_hosts)/sizeof(managed_hosts[0]);i++) if(!strcasecmp(host,managed_hosts[i])) return true;
    return false;
}
static const char *authority_host(const char *a,unsigned port,bool require_port) {
    size_t count=managed?sizeof(managed_hosts)/sizeof(managed_hosts[0]):1;
    for(size_t i=0;i<count;i++) {
        const char *host=managed?managed_hosts[i]:allowed;
        char expected[260]; int n=snprintf(expected,sizeof(expected),"%s:%u",host,port);
        if(n<0||(size_t)n>=sizeof(expected)) continue;
        if(!strcasecmp(a,expected)||(!require_port&&!strcasecmp(a,host))) return host;
    }
    return NULL;
}
static void parse_http(void) {
    size_t end=0;
    for(size_t i=3;i<inlen;i++) if(!memcmp(input+i-3,"\r\n\r\n",4)) { end=i+1; break; }
    if(!end) { if(inlen==sizeof(input)) reply_http(400); return; }
    for(size_t i=0;i<end;i++) if(input[i]==0 || (input[i]<32&&input[i]!='\r'&&input[i]!='\n'&&input[i]!='\t') || input[i]>=127) { reply_http(400); return; }
    char line[4097]; memcpy(line,input,end); line[end]=0;
    char *eol=strstr(line,"\r\n"); if(!eol) { reply_http(400); return; } *eol=0;
    char method[8], target[2048], version[16], extra;
    if(sscanf(line,"%7s %2047s %15s %c",method,target,version,&extra)!=3 ||
       (strcmp(version,"HTTP/1.1")&&strcmp(version,"HTTP/1.0"))) { reply_http(400); return; }
    if(!strcmp(method,"CONNECT")) {
        const char *dest=authority_host(target,443,true);
        if(!dest||!subscribed) { reply_http(403); return; }
        protocol=HTTP_CONNECT; consume(end); open_destination(dest,443); return;
    }
    if(strcmp(method,"GET")&&strcmp(method,"HEAD")) { reply_http(403); return; }
    if(strncasecmp(target,"http://",7)||!subscribed) { reply_http(403); return; }
    char *host=target+7; char *path=strpbrk(host,"/?#");
    if(path&&*path!='/'&&*path!='?') { reply_http(400); return; }
    size_t hn=path?(size_t)(path-host):strlen(host);
    if(!hn||hn>=260) { reply_http(400); return; }
    char auth[260]; memcpy(auth,host,hn); auth[hn]=0;
    const char *dest=authority_host(auth,80,false);
    if(!dest) { reply_http(403); return; }
    if(path&&strchr(path,'#')) { reply_http(400); return; }
    if(inlen!=end) { reply_http(400); return; } /* no pipelining or request body */
    /* Intentionally do not forward original headers, credentials, cookies or bodies. */
    const char *uri=path?path:"/";
    int n=snprintf((char*)input,sizeof(input),"%s %s%s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n",
                   method,*uri=='?'?"/":"",uri,dest);
    if(n<0||(size_t)n>=sizeof(input)) { reply_http(400); return; }
    inlen=(size_t)n; protocol=HTTP_FETCH; open_destination(dest,80);
}
static void parse_client(void) {
    if(phase==HTTP_HEADERS) { parse_http(); return; }
    if(phase==GREETING && inlen>=2) {
        size_t n=2u+input[1];
        if(inlen<n) return;
        bool noauth=false;
        for(size_t k=2;k<n;k++) if(input[k]==0) noauth=true;
        uint8_t r[2]={5,(input[0]==5&&noauth)?0:255};
        consume(n); if(!queue_bytes(r,2)) return;
        if(r[1]) { phase=DRAIN; deadline=time(NULL)+5; return; }
        phase=REQUEST;
    }
    if(phase==REQUEST && inlen>=4) {
        if(input[0]!=5 || input[2]!=0 || input[1]!=1) { reply_socks(7); return; }
        if(input[3]!=3) { reply_socks(8); return; } /* remote DNS / domain only */
        if(inlen<5) return;
        size_t hn=input[4], n=hn+7;
        if(!hn||hn>250) { reply_socks(8); return; }
        if(inlen<n) return;
        char host[251];
        memcpy(host,input+5,hn); host[hn]=0;
        unsigned port=((unsigned)input[5+hn]<<8)|input[6+hn];
        if(strlen(host)!=hn||!valid_host(host)||!host_allowed(host)||(port!=80&&port!=443)||!subscribed) {
            puts("SOCKS request denied (hostname/port allowlist or BLE not ready)"); reply_socks(2); return;
        }
        consume(n); open_destination(host,port);
    }
    if(phase==RELAY && inlen && txlen<4096) {
        size_t n=inlen>384?384:inlen;
        if(!frame(3,input,n)) { puts("DATA queue unavailable"); end_client(true); return; }
        consume(n); up+=(unsigned long)n; deadline=time(NULL)+90;
    }
}
static int make_listener(unsigned port) {
    int fd=socket(AF_INET,SOCK_STREAM|SOCK_NONBLOCK|SOCK_CLOEXEC,0);
    if(fd<0) return -1;
    int on=1; setsockopt(fd,SOL_SOCKET,SO_REUSEADDR,&on,sizeof(on));
    struct sockaddr_in a={0}; a.sin_family=AF_INET; a.sin_port=htons((uint16_t)port); a.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
    if(bind(fd,(struct sockaddr*)&a,sizeof(a))||listen(fd,1)) { close(fd); return -1; }
    return fd;
}
static void pump_client(void) {
    if(client<0 && registered && subscribed && !txlen && (!managed || (lease_until && tun_state()==2))) {
        int fd=accept(listener,NULL,NULL);
        bool http=false;
        if(fd<0) { fd=accept(http_listener,NULL,NULL); http=fd>=0; }
        if(fd>=0) {
            if(fcntl(fd,F_SETFL,O_NONBLOCK)<0||fcntl(fd,F_SETFD,FD_CLOEXEC)<0) { close(fd); return; }
            client=fd; phase=http?HTTP_HEADERS:GREETING; protocol=http?HTTP_PENDING:SOCKS; inlen=outlen=0; up=down=0; deadline=time(NULL)+15;
            puts(http?"Local HTTP proxy client connected":"Local SOCKS5 client connected");
        }
    }
    if(client<0) return;
    if(time(NULL)>=deadline) { puts("SOCKS timeout"); end_client(true); return; }
    if(outlen) {
        ssize_t n=send(client,output,outlen,MSG_NOSIGNAL);
        if(n>0) { memmove(output,output+n,outlen-(size_t)n); outlen-=(size_t)n; }
        else if(n==0 || (errno!=EAGAIN&&errno!=EWOULDBLOCK&&errno!=EINTR)) { puts("Local socket write failed"); end_client(true); return; }
    }
    if(phase==DRAIN) { if(!outlen) end_client(false); return; }
    if(phase!=WAIT_OPEN && !(phase==RELAY&&protocol==HTTP_FETCH) && inlen<sizeof(input) && txlen<4096) {
        ssize_t n=recv(client,input+inlen,sizeof(input)-inlen,0);
        if(n>0) inlen+=(size_t)n;
        else if(n==0) { if(!inlen) { puts("Local client EOF"); end_client(true); return; } }
        else if(errno!=EAGAIN&&errno!=EWOULDBLOCK&&errno!=EINTR) { perror("Local socket read"); end_client(true); return; }
    }
    parse_client();
}
static bool feed(const uint8_t *p,size_t n) {
    if(n>sizeof(rx)-used) { used=0; return false; }
    memcpy(rx+used,p,n); used+=n;
    while(used>=2) {
        size_t body=((size_t)rx[0]<<8)|rx[1];
        if(body<3||body>515) { printf("Invalid BLE frame length %zu\n",body); used=0; return false; }
        if(used<body+2) break;
        uint8_t chunk[517]; memcpy(chunk,rx,body+2);
        memmove(rx,rx+body+2,used-body-2); used-=body+2;
        inbound(chunk[2],((unsigned)chunk[3]<<8)|chunk[4],chunk+5,body-3);
    }
    return true;
}
static DBusHandlerResult handle(DBusConnection *c,DBusMessage *m,void *u) {
    (void)c; (void)u;
    if(dbus_message_get_type(m)!=DBUS_MESSAGE_TYPE_METHOD_CALL) return DBUS_HANDLER_RESULT_NOT_YET_HANDLED;
    const char *sender=dbus_message_get_sender(m);
    if(!sender||strcmp(sender,owner)) { send_msg(dbus_message_new_error(m,DBUS_ERROR_ACCESS_DENIED,"Only BlueZ")); return DBUS_HANDLER_RESULT_HANDLED; }
    const char *path=dbus_message_get_path(m);
    bool svc=path&&!strcmp(path,SVC), ntf=path&&!strcmp(path,NTF), wrt=path&&!strcmp(path,WRT), wide=path&&!strcmp(path,WIDE), ctrl=managed&&path&&!strcmp(path,GATT_TUN_CONTROL_PATH), term=managed&&path&&!strcmp(path,TERM_CHAR);
    DBusMessage *r=NULL; DBusMessageIter i,a;
    if(path&&!strcmp(path,ROOT)&&dbus_message_is_method_call(m,OI,"GetManagedObjects")) {
        r=dbus_message_new_method_return(m); if(!r) exit(1); dbus_message_iter_init_append(r,&i);
        open_c(&i,DBUS_TYPE_ARRAY,"{oa{sa{sv}}}",&a); object(&a,SVC,SI); object(&a,NTF,GI); object(&a,WRT,GI); object(&a,WIDE,GI); if(managed) { object(&a,GATT_TUN_CONTROL_PATH,GI); object(&a,TERM_CHAR,GI); } close_c(&i,&a);
    } else if((svc||ntf||wrt||wide||ctrl||term)&&dbus_message_is_method_call(m,PI,"GetAll")) {
        const char *iface=NULL;
        if(!dbus_message_get_args(m,NULL,DBUS_TYPE_STRING,&iface,DBUS_TYPE_INVALID)||strcmp(iface,svc?SI:GI))
            r=dbus_message_new_error(m,DBUS_ERROR_INVALID_ARGS,"Unknown interface");
        else { r=dbus_message_new_method_return(m); if(!r) exit(1); dbus_message_iter_init_append(r,&i); open_c(&i,DBUS_TYPE_ARRAY,"{sv}",&a); properties(&a,path); close_c(&i,&a); }
    } else if(ntf&&dbus_message_is_method_call(m,GI,"StartNotify")) {
        notify_chunk=20; subscribed=true; puts("iPhone subscribed. Enable NetBridge and connect a local SOCKS5 client.");
        r=dbus_message_new_method_return(m); signal_value(NULL,0);
    } else if(ntf&&dbus_message_is_method_call(m,GI,"StopNotify")) {
        notify_chunk=20; subscribed=false; if(managed) { stop_tun(); terminal_stop(); } end_client(false); used=0; txlen=0; puts("GATT notifications stopped");
        r=dbus_message_new_method_return(m); signal_value(NULL,0);
    } else if(term&&dbus_message_is_method_call(m,GI,"ReadValue")) {
        if(!dbus_message_has_signature(m,"a{sv}")||!dbus_message_iter_init(m,&i)||!peer_option(&i)) goto unauthorized;
        if(!zero_offset(&i)) goto invalid;
        uint8_t buf[180]; size_t cap=notify_chunk<sizeof(buf)?notify_chunk:sizeof(buf);
        const uint8_t *p=buf; int n=(int)terminal_read(buf,cap);
        r=dbus_message_new_method_return(m); if(!r) exit(1); dbus_message_iter_init_append(r,&i);
        open_c(&i,DBUS_TYPE_ARRAY,"y",&a); must(dbus_message_iter_append_fixed_array(&a,DBUS_TYPE_BYTE,&p,n)); close_c(&i,&a);
    } else if(term&&dbus_message_is_method_call(m,GI,"WriteValue")) {
        const uint8_t *p=NULL; int n=0;
        if(!dbus_message_has_signature(m,"aya{sv}")||!dbus_message_iter_init(m,&i)) goto invalid;
        dbus_message_iter_recurse(&i,&a); dbus_message_iter_get_fixed_array(&a,&p,&n);
        if(!dbus_message_iter_next(&i)||!peer_option(&i)) goto unauthorized;
        if(!zero_offset(&i)||n<1||n>244) goto invalid;
        if(p[0]==0&&n==1) { terminal_stop(); term_failed=false; }
        else if(p[0]==1&&n==1) {
            if(!terminal_allowed()) goto unauthorized;
            if(!terminal_start()) { term_failed=true; send_msg(dbus_message_new_error(m,"org.bluez.Error.Failed","Terminal unavailable or already active")); return DBUS_HANDLER_RESULT_HANDLED; }
        } else if(p[0]==2&&n>1) {
            if(!terminal_allowed()||!terminal_write(p+1,(size_t)n-1)) goto invalid;
        } else goto invalid;
        r=dbus_message_new_method_return(m);
    } else if(ctrl&&dbus_message_is_method_call(m,GI,"ReadValue")) {
        if(!dbus_message_has_signature(m,"a{sv}")||!dbus_message_iter_init(m,&i)||!peer_option(&i)) goto unauthorized;
        uint8_t state=tun_state(); const uint8_t *p=&state;
        r=dbus_message_new_method_return(m); if(!r) exit(1); dbus_message_iter_init_append(r,&i);
        open_c(&i,DBUS_TYPE_ARRAY,"y",&a); must(dbus_message_iter_append_fixed_array(&a,DBUS_TYPE_BYTE,&p,1)); close_c(&i,&a);
    } else if(ctrl&&dbus_message_is_method_call(m,GI,"WriteValue")) {
        const uint8_t *p=NULL; int n=0;
        if(!dbus_message_has_signature(m,"aya{sv}")||!dbus_message_iter_init(m,&i)) goto invalid;
        dbus_message_iter_recurse(&i,&a); dbus_message_iter_get_fixed_array(&a,&p,&n);
        if(!dbus_message_iter_next(&i)||!peer_option(&i)||!subscribed) goto unauthorized;
        if(n!=1||p[0]>1) goto invalid;
        if(p[0]) {
            if(!start_tun()) { send_msg(dbus_message_new_error(m,"org.bluez.Error.Failed","TUN startup pending or failed")); return DBUS_HANDLER_RESULT_HANDLED; }
        } else { stop_tun(); tun_failed=false; }
        r=dbus_message_new_method_return(m);
    } else if((wrt||wide)&&dbus_message_is_method_call(m,GI,"WriteValue")) {
        const uint8_t *p=NULL; int n=0;
        if(!dbus_message_has_signature(m,"aya{sv}")||!dbus_message_iter_init(m,&i)) goto invalid;
        dbus_message_iter_recurse(&i,&a); dbus_message_iter_get_fixed_array(&a,&p,&n);
        if(managed&&(!dbus_message_iter_next(&i)||!peer_option(&i))) goto unauthorized;
        if(n<=0||n>(wide?244:20)||!subscribed||!feed(p,(size_t)n)) { end_client(true); goto invalid; }
        static int largest=0;
        if(n>largest) { largest=n; printf("Largest BLE write: %d bytes (%s)\n",n,wide?"wide":"legacy"); }
        r=dbus_message_new_method_return(m);
    } else r=dbus_message_new_error(m,DBUS_ERROR_UNKNOWN_METHOD,"Unsupported method");
    send_msg(r); return DBUS_HANDLER_RESULT_HANDLED;
unauthorized:
    send_msg(dbus_message_new_error(m,"org.bluez.Error.NotAuthorized","Enrolled peer required"));
    return DBUS_HANDLER_RESULT_HANDLED;
invalid:
    send_msg(dbus_message_new_error(m,"org.bluez.Error.InvalidValueLength","Invalid bridge fragment"));
    return DBUS_HANDLER_RESULT_HANDLED;
}
static DBusObjectPathVTable vtable={.message_function=handle};

int main(int argc,char **argv) {
    if(argc==3 && !strcmp(argv[1],"--allow-host") && valid_host(argv[2])) allowed=argv[2];
    else if(argc==3 && !strcmp(argv[1],"--auto-tun") && set_peer(argv[2])) managed=true;
    else if(argc!=1) { fprintf(stderr,"Usage: %s [--allow-host public.example | --auto-tun AA:BB:CC:DD:EE:FF]\n",argv[0]); return 2; }
    if(managed && (geteuid()!=0 || access("/run/asteroidlink",W_OK)!=0)) {
        fputs("Auto mode requires root and the systemd runtime directory\n",stderr); return 2;
    }
    setvbuf(stdout,NULL,_IOLBF,0);
    struct sigaction sa={0}; sa.sa_handler=on_signal; sigemptyset(&sa.sa_mask);
    sigaction(SIGTERM,&sa,NULL); sigaction(SIGINT,&sa,NULL);
    DBusError err; dbus_error_init(&err); bus=dbus_bus_get(DBUS_BUS_SYSTEM,&err);
    if(!bus) { fprintf(stderr,"System bus: %s\n",err.message); return 1; }
    dbus_connection_set_exit_on_disconnect(bus,FALSE);
    DBusMessage *m=dbus_message_new_method_call(DBUS_SERVICE_DBUS,DBUS_PATH_DBUS,DBUS_INTERFACE_DBUS,"GetNameOwner");
    const char *name="org.bluez"; must(dbus_message_append_args(m,DBUS_TYPE_STRING,&name,DBUS_TYPE_INVALID));
    DBusMessage *reply=dbus_connection_send_with_reply_and_block(bus,m,5000,&err); dbus_message_unref(m);
    if(!reply) { fprintf(stderr,"BlueZ: %s\n",err.message); return 1; }
    const char *unique=NULL;
    if(!dbus_message_get_args(reply,NULL,DBUS_TYPE_STRING,&unique,DBUS_TYPE_INVALID)||strlen(unique)>=sizeof(owner)) return 1;
    strcpy(owner,unique); dbus_message_unref(reply);
    must(dbus_connection_register_fallback(bus,ROOT,&vtable,NULL));
    m=dbus_message_new_method_call(owner,"/org/bluez/hci0","org.bluez.GattManager1","RegisterApplication");
    DBusMessageIter i,a; dbus_message_iter_init_append(m,&i); str(&i,DBUS_TYPE_OBJECT_PATH,ROOT); open_c(&i,DBUS_TYPE_ARRAY,"{sv}",&a); close_c(&i,&a);
    DBusPendingCall *pending=NULL; must(dbus_connection_send_with_reply(bus,m,&pending,15000)); dbus_message_unref(m);
    if(!pending) return 1;
    listener=make_listener(1080); if(listener<0) { perror("SOCKS bind 127.0.0.1:1080"); return 1; }
    http_listener=make_listener(8080); if(http_listener<0) { perror("HTTP bind 127.0.0.1:8080"); close(listener); return 1; }
    printf("Native NetBridge r8 PID %ld; SOCKS5 127.0.0.1:1080; HTTP 127.0.0.1:8080; allow=%s:80/443\n",(long)getpid(),allowed);
    if(managed) printf("Auto NetBridge: enrolled peer %s; allow=example.com,speed.cloudflare.com,release.asteroidos.org,bin.entware.net; waiting for iPhone ON\n",peer_path);
    while(!quit&&dbus_connection_read_write_dispatch(bus,10)) {
        if(!registered&&dbus_pending_call_get_completed(pending)) {
            reply=dbus_pending_call_steal_reply(pending);
            if(!reply||dbus_message_get_type(reply)!=DBUS_MESSAGE_TYPE_METHOD_RETURN) {
                fprintf(stderr,"GATT registration failed: %s\n",reply?dbus_message_get_error_name(reply):"no reply");
                if(reply) dbus_message_unref(reply);
                break;
            }
            dbus_message_unref(reply); registered=true; puts("GATT registered. Reconnect the iPhone to discover the service.");
        }
        service_tun();
        if(managed) terminal_tick();
        pump_client();
        flush_tx();
    }
    if(managed) {
        terminal_stop();
        if(term_pid>0) { while(waitpid(term_pid,NULL,0)<0&&errno==EINTR) {} }
        stop_tun();
        if(tun_pid>0) { while(waitpid(tun_pid,NULL,0)<0 && errno==EINTR) {} }
        (void)unlink(TUN_READY);
    }
    end_client(true);
    if(listener>=0) close(listener);
    if(http_listener>=0) close(http_listener);
    dbus_pending_call_unref(pending);
    dbus_connection_unregister_object_path(bus,ROOT);
    dbus_connection_flush(bus); dbus_connection_unref(bus);
    return registered?0:1;
}

