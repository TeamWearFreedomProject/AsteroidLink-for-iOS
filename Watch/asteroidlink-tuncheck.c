#define _DEFAULT_SOURCE
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/ioctl.h>
#include <net/if.h>
#include <linux/if_tun.h>
int main(void) {
    int fd=open("/dev/net/tun",O_RDWR|O_CLOEXEC);
    if(fd<0){perror("open /dev/net/tun");return 1;}
    struct ifreq req; memset(&req,0,sizeof(req));
    req.ifr_flags=IFF_TUN|IFF_NO_PI;
    snprintf(req.ifr_name,sizeof(req.ifr_name),"alprobe%%d");
    if(ioctl(fd,TUNSETIFF,&req)<0){perror("TUNSETIFF");close(fd);return 2;}
    printf("TUNSETIFF OK: %s (temporary, no routes or addresses configured)\n",req.ifr_name);
    close(fd);
    printf("TUN fd closed; nonpersistent interface released.\n");
    return 0;
}
