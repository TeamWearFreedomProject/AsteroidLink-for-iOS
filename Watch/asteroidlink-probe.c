/* Native, single-destination NetBridge smoke test for dory.
 * No SOCKS listener, routing changes or persistent installation.
 * Only a locally triggered HTTP GET to example.com:80. */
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

#define ROOT "/org/asteroidlink"
#define SVC ROOT "/service0"
#define NTF SVC "/char0"
#define WRT SVC "/char1"
#define GI "org.bluez.GattCharacteristic1"
#define SI "org.bluez.GattService1"
#define PI "org.freedesktop.DBus.Properties"
#define OI "org.freedesktop.DBus.ObjectManager"
#define UUID "6DAF51E0-BE17-4A9F-A02D-11771829000"
#define SID 1
static DBusConnection *bus;
static char owner[128];
static volatile sig_atomic_t quit, trigger;
static bool subscribed, registered;
static unsigned state; /* 0 idle, 1 waiting OPEN_OK, 2 waiting HTTP */
static uint8_t rx[1024];
static size_t used, total, line_len;
static char status_line[160];
static bool got_line;
static time_t deadline;

static void on_signal(int s) { if (s == SIGUSR1) trigger = 1; else quit = 1; }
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
static void properties(DBusMessageIter *a,const char *path) {
    if (!strcmp(path,SVC)) { prop_s(a,"UUID",DBUS_TYPE_STRING,UUID "1"); prop_b(a,"Primary",TRUE); }
    else {
        bool notify=!strcmp(path,NTF);
        prop_s(a,"UUID",DBUS_TYPE_STRING,notify?UUID "2":UUID "3");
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
static void frame(uint8_t kind,const uint8_t *data,size_t n) {
    if(!subscribed || n>512) return;
    uint8_t buf[517]; size_t body=n+3;
    buf[0]=(uint8_t)(body>>8); buf[1]=(uint8_t)body; buf[2]=kind; buf[3]=0; buf[4]=SID;
    if(n) memcpy(buf+5,data,n);
    for(size_t off=0;off<n+5;off+=20) {
        size_t left=n+5-off; signal_value(buf+off,(int)(left>20?20:left));
        dbus_connection_flush(bus);
        struct timespec delay={0,20000000}; nanosleep(&delay,NULL);
    }
}
static void reset(void) { state=0; used=0; total=0; line_len=0; got_line=false; }
static void finish(const char *why) { printf("%s; HTTP bytes received=%zu\n",why,total); reset(); }
static void inbound(uint8_t kind,unsigned sid,const uint8_t *p,size_t n) {
    if(sid!=SID || !state) return;
    if(kind==2 && state==1) {
        static const char req[]="GET / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n";
        puts("OPEN_OK: iPhone connected to example.com:80"); state=2; deadline=time(NULL)+45;
        frame(3,(const uint8_t*)req,sizeof(req)-1);
    } else if(kind==3 && state==2) {
        total+=n;
        for(size_t k=0;k<n&&!got_line;k++) {
            if(p[k]=='\n') {
                status_line[line_len]=0; printf("HTTP status line: %s\n",status_line); got_line=true;
            } else if(p[k]>=32&&p[k]<127&&line_len<sizeof(status_line)-1) status_line[line_len++]=(char)p[k];
        }
        if(total>=8192) { frame(4,NULL,0); finish("Response limit reached"); }
    } else if(kind==4) finish(got_line?"TCP closed after HTTP response":"TCP closed before HTTP response");
    else if(kind==5) finish("OPEN_FAIL from iPhone");
}
static bool feed(const uint8_t *p,size_t n) {
    if(n>sizeof(rx)-used) { used=0; return false; }
    memcpy(rx+used,p,n); used+=n;
    while(used>=2) {
        size_t body=((size_t)rx[0]<<8)|rx[1];
        if(body<3||body>515) { used=0; return false; }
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
    bool svc=path&&!strcmp(path,SVC), ntf=path&&!strcmp(path,NTF), wrt=path&&!strcmp(path,WRT);
    DBusMessage *r=NULL; DBusMessageIter i,a;
    if(path&&!strcmp(path,ROOT)&&dbus_message_is_method_call(m,OI,"GetManagedObjects")) {
        r=dbus_message_new_method_return(m); if(!r) exit(1); dbus_message_iter_init_append(r,&i);
        open_c(&i,DBUS_TYPE_ARRAY,"{oa{sa{sv}}}",&a); object(&a,SVC,SI); object(&a,NTF,GI); object(&a,WRT,GI); close_c(&i,&a);
    } else if((svc||ntf||wrt)&&dbus_message_is_method_call(m,PI,"GetAll")) {
        const char *iface=NULL;
        if(!dbus_message_get_args(m,NULL,DBUS_TYPE_STRING,&iface,DBUS_TYPE_INVALID)||strcmp(iface,svc?SI:GI))
            r=dbus_message_new_error(m,DBUS_ERROR_INVALID_ARGS,"Unknown interface");
        else { r=dbus_message_new_method_return(m); if(!r) exit(1); dbus_message_iter_init_append(r,&i); open_c(&i,DBUS_TYPE_ARRAY,"{sv}",&a); properties(&a,path); close_c(&i,&a); }
    } else if(ntf&&dbus_message_is_method_call(m,GI,"StartNotify")) {
        subscribed=true; puts("iPhone subscribed. Enable NetBridge, then trigger the local probe.");
        r=dbus_message_new_method_return(m); signal_value(NULL,0);
    } else if(ntf&&dbus_message_is_method_call(m,GI,"StopNotify")) {
        subscribed=false; reset(); puts("GATT notifications stopped");
        r=dbus_message_new_method_return(m); signal_value(NULL,0);
    } else if(wrt&&dbus_message_is_method_call(m,GI,"WriteValue")) {
        const uint8_t *p=NULL; int n=0;
        if(!dbus_message_has_signature(m,"aya{sv}")||!dbus_message_iter_init(m,&i)) goto invalid;
        dbus_message_iter_recurse(&i,&a); dbus_message_iter_get_fixed_array(&a,&p,&n);
        if(n<=0||n>20||!subscribed||!feed(p,(size_t)n)) goto invalid;
        r=dbus_message_new_method_return(m);
    } else r=dbus_message_new_error(m,DBUS_ERROR_UNKNOWN_METHOD,"Unsupported method");
    send_msg(r); return DBUS_HANDLER_RESULT_HANDLED;
invalid:
    send_msg(dbus_message_new_error(m,"org.bluez.Error.InvalidValueLength","Invalid bridge fragment"));
    return DBUS_HANDLER_RESULT_HANDLED;
}
static DBusObjectPathVTable vtable={.message_function=handle};

int main(void) {
    setvbuf(stdout,NULL,_IOLBF,0);
    struct sigaction sa={0}; sa.sa_handler=on_signal; sigemptyset(&sa.sa_mask);
    sigaction(SIGUSR1,&sa,NULL); sigaction(SIGTERM,&sa,NULL); sigaction(SIGINT,&sa,NULL);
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
    printf("Native NetBridge probe PID %ld; registration pending\n",(long)getpid());
    while(!quit&&dbus_connection_read_write_dispatch(bus,100)) {
        if(!registered&&dbus_pending_call_get_completed(pending)) {
            reply=dbus_pending_call_steal_reply(pending);
            if(!reply||dbus_message_get_type(reply)!=DBUS_MESSAGE_TYPE_METHOD_RETURN) {
                fprintf(stderr,"GATT registration failed: %s\n",reply?dbus_message_get_error_name(reply):"no reply");
                if(reply) dbus_message_unref(reply);
                break;
            }
            dbus_message_unref(reply); registered=true; puts("GATT registered. Reconnect the iPhone to discover the service.");
        }
        if(trigger) {
            trigger=0;
            if(!registered||!subscribed||state) puts("Not ready (or probe already running).");
            else {
                const uint8_t host[]={0,80,'e','x','a','m','p','l','e','.','c','o','m'};
                reset(); state=1; deadline=time(NULL)+30; puts("Opening example.com:80 via iPhone"); frame(1,host,sizeof(host));
            }
        }
        if(state&&time(NULL)>=deadline) { frame(4,NULL,0); finish("Probe timed out"); }
    }
    if(state) frame(4,NULL,0);
    dbus_pending_call_unref(pending);
    dbus_connection_unregister_object_path(bus,ROOT);
    dbus_connection_flush(bus); dbus_connection_unref(bus);
    return registered?0:1;
}
