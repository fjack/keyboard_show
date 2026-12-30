#include "KeyboardHID.h"
#include <IOKit/hid/IOHIDManager.h>
#include <IOKit/IOKitLib.h>
#include <Carbon/Carbon.h>
#include <mach/mach_time.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <errno.h>
#include <pthread.h>

struct ks_device {
    IOHIDDeviceRef ref;
    uint64_t registry;
    int lock;
    int opened;
};

// Carbon's query can be reached from the main loop and the USB worker.
int ks_secure(void) {
    static pthread_mutex_t lock=PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&lock);
    int secure=IsSecureEventInputEnabled()!=0;
    pthread_mutex_unlock(&lock);
    return secure;
}
static int num(IOHIDDeviceRef d, CFStringRef key){
    CFTypeRef value=IOHIDDeviceGetProperty(d,key); int out=-1;
    if(value && CFGetTypeID(value)==CFNumberGetTypeID())
        CFNumberGetValue(value,kCFNumberIntType,&out);
    return out;
}
static const char *str_property(IOHIDDeviceRef d,CFStringRef key,char dst[64]) {
    CFTypeRef value=IOHIDDeviceGetProperty(d,key);
    return value && CFGetTypeID(value)==CFStringGetTypeID() &&
        CFStringGetCString(value,dst,64,kCFStringEncodingUTF8) ? dst : "";
}
int ks_matches(int vendor,int product,int version,int feature,int page,int usage,
               const char *manufacturer,const char *title,const char *transport) {
    return vendor==0x05ac && product==0x024f && version==0x0201 && feature==64 &&
           page==1 && usage==6 && manufacturer && title && transport &&
           !strcmp(manufacturer,"Royuan") && !strcmp(title,"Gaming Keyboard") &&
           !strcmp(transport,"USB");
}
static int match(IOHIDDeviceRef d) {
    char manufacturer[64],product[64],transport[64];
    return ks_matches(num(d,CFSTR("VendorID")),num(d,CFSTR("ProductID")),
            num(d,CFSTR("VersionNumber")),num(d,CFSTR("MaxFeatureReportSize")),
            num(d,CFSTR("PrimaryUsagePage")),num(d,CFSTR("PrimaryUsage")),
            str_property(d,CFSTR("Manufacturer"),manufacturer),
            str_property(d,CFSTR("Product"),product),
            str_property(d,CFSTR("Transport"),transport));
}
static int enumerate(int *count,IOHIDDeviceRef *out) {
    if(!count) return KS_UNEXPECTED;
    *count=0;io_iterator_t it=0;
    if(IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching("IOHIDDevice"),&it)) return KS_TRANSPORT;
    io_service_t s;IOHIDDeviceRef selected=NULL;
    while((s=IOIteratorNext(it))){
        IOHIDDeviceRef item=IOHIDDeviceCreate(kCFAllocatorDefault,s);
        IOObjectRelease(s);
        if(!item)continue;
        if(match(item)) {
            (*count)++;
            if(!selected){ selected=item;continue; }
        }
        CFRelease(item);
    }
    IOObjectRelease(it);
    if(out && *count==1) *out=selected;
    else if(selected) CFRelease(selected);
    return *count>1 ? KS_MULTIPLE : (*count ? KS_OK : KS_DISCONNECTED);
}
int ks_inventory(int *matched){return enumerate(matched,NULL);}
// No device open and no input reports. A new registry ID catches rapid replug,
// even if both consecutive polls see one device on the original USB port.
int ks_registry_id(uint64_t *registryID){
    if(!registryID)return KS_UNEXPECTED;
    *registryID=0;
    IOHIDDeviceRef d=NULL;
    int matched=0,rc=enumerate(&matched,&d);
    if(rc)return rc;
    IOReturn r=IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(d),registryID);
    CFRelease(d);
    return (r || !*registryID) ? KS_TRANSPORT : KS_OK;
}
static int map_error(IOReturn err) {
    if(err==kIOReturnNotPermitted || err==kIOReturnNotPrivileged)return ks_secure()?KS_SECURE:KS_DENIED;
    if(err==kIOReturnExclusiveAccess || err==kIOReturnBusy)return KS_BUSY;
    if(err==kIOReturnNotOpen || err==kIOReturnNoDevice || err==kIOReturnOffline)return KS_DISCONNECTED;
    return KS_TRANSPORT;
}
static uint8_t check(const uint8_t *p,size_t n) {
    unsigned total=0; for(size_t k=0;k<n;k++)total+=p[k];
    return 0xff-(total&255);
}
// The lighting handle has no input subscription. Feature reports here are
// limited to identity, backlight and the currently addressed 384-byte picture.
// No input reports, key logger, profile changes or vendor-specific raw command API.
static int read_report(ks_device *dev,uint8_t op,uint8_t page,uint8_t data[64]) {
    if(!dev||!dev->opened||!data)return KS_UNEXPECTED;
    if(!((op==0x8f||op==0x87) && page==0) && !(op==0x8c && page<6))return KS_UNSUPPORTED;
    uint8_t req[64]={0}; req[0]=op;req[2]=page;req[7]=check(req,7);
    IOReturn err=IOHIDDeviceSetReport(dev->ref,kIOHIDReportTypeFeature,0,req,64);
    if(err)return map_error(err);
    usleep(50000);
    CFIndex len=64;
    err=IOHIDDeviceGetReport(dev->ref,kIOHIDReportTypeFeature,0,data,&len);
    if(err)return map_error(err);
    if(len!=64 || !memcmp(data,req,64) || (op!=0x8c && data[0]!=op))return KS_UNEXPECTED;
    return KS_OK;
}
int ks_model_matches(const uint8_t *data,size_t len){
    return data && len==64 && data[0]==0x8f && data[1]==0x20 && data[2]==0x04 && !data[3] && !data[4];
}
void ks_close(ks_device *dev) {
    if(!dev)return;
    if(dev->opened)IOHIDDeviceClose(dev->ref,kIOHIDOptionsTypeNone);
    if(dev->ref)CFRelease(dev->ref);
    if(dev->lock>=0)close(dev->lock);
    free(dev);
}
int ks_open(ks_device **device, uint64_t *registryID) {
    if(!device||!registryID)return KS_UNEXPECTED;
    *device=NULL;*registryID=0;
    ks_device *dev=calloc(1,sizeof(*dev));if(!dev)return KS_TRANSPORT;dev->lock=-1;
    char filename[128];
    snprintf(filename,sizeof(filename),"/tmp/keyboard-show-%u.lock",(unsigned)getuid());
    dev->lock=open(filename,O_RDWR|O_CREAT|O_CLOEXEC|O_NOFOLLOW,0600);
    struct stat meta;
    if(dev->lock<0||fstat(dev->lock,&meta)||meta.st_uid!=getuid()|| !S_ISREG(meta.st_mode)||
       flock(dev->lock,LOCK_EX|LOCK_NB)) {ks_close(dev);return KS_BUSY;}
    int matched,rc=enumerate(&matched,&dev->ref);
    if(rc){ks_close(dev);return rc;}
    if(IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(dev->ref),&dev->registry)){
        ks_close(dev);return KS_TRANSPORT;
    }
    IOReturn err=IOHIDDeviceOpen(dev->ref,kIOHIDOptionsTypeNone);
    if(err){ks_close(dev);return map_error(err);}
    dev->opened=1;
    uint8_t data[64]={0};
    rc=read_report(dev,0x8f,0,data);
    if(rc || !ks_model_matches(data,sizeof data)){ks_close(dev);return rc?rc:KS_UNSUPPORTED;}
    *device=dev;*registryID=dev->registry;return KS_OK;
}
uint32_t ks_location(ks_device *device){
    if(!device || !device->opened)return 0;
    int value=num(device->ref,CFSTR("LocationID"));
    return value == -1?0:(uint32_t)value;
}
// Input validity does not authorize sending these parameters as output.
static int observed_light(const uint8_t *v,size_t count) {
    return v && count==7 && v[0]<=19 && v[1]<=6 && v[2]<=6 && (v[3]>>4)<=4;
}
int ks_light_read(ks_device *device,uint8_t *dst,size_t count) {
    if(!dst||count!=7)return KS_UNEXPECTED;
    uint8_t data[64]={0};
    int rc=read_report(device,0x87,0,data);
    if(rc)return rc;
    if(!observed_light(data+1,7))return KS_UNEXPECTED;
    memcpy(dst,data+1,7);return KS_OK;
}
int ks_board_read(ks_device *device,uint8_t *light,size_t light_count,uint8_t *dst,size_t count) {
    if(!light||light_count!=7||!dst||count!=384)return KS_UNEXPECTED;
    uint8_t before[7],after[7],buf[384];
    int rc=ks_light_read(device,before,sizeof before); if(rc)return rc;
    if((before[3]>>4)>2)return KS_UNSUPPORTED;
    for(unsigned p=0;p<6;p++){
        rc=read_report(device,0x8c,p,buf+64*p);
        if(rc)return rc;
        usleep(25000);
    }
    rc=ks_light_read(device,after,sizeof after); if(rc)return rc;
    if(memcmp(before,after,7))return KS_CANCELLED;
    memcpy(dst,buf,384);
    memcpy(light,after,7);
    return KS_OK;
}
int ks_picture_read(ks_device *device,uint8_t *dst,size_t count) {
    uint8_t light[7];
    return ks_board_read(device,light,sizeof light,dst,count);
}

// Solid, picture 1, or vertical bars with a single host-selected colour.
int ks_managed_light(const uint8_t *v,size_t count) {
    if(!v || count!=7 || v[1]!=2 || v[2]<1 || v[2]>4) return 0;
    return (v[0]==1 && v[3]==7) ||
           (v[0]==19 && v[3]==4 && (v[4] || v[5] || v[6])) ||
           (v[0]==13 && v[3]==0 && v[4]==0 && v[5]==200 && v[6]==200);
}
static const uint8_t original_mode[7]={1,2,4,7,102,217,255};
int ks_encode_light(const uint8_t *params,size_t count,uint8_t *packet,size_t capacity) {
    if(!packet || capacity!=64 || !ks_managed_light(params,count))return KS_UNSUPPORTED;
    if(params[0]!=19 && memcmp(params,original_mode,7))return KS_UNSUPPORTED;
    memset(packet,0,64);packet[0]=0x07;
    memcpy(packet+1,params,7);packet[8]=check(packet,8);
    return KS_OK;
}
int ks_encode_page(const uint8_t *image,size_t count,unsigned page,uint8_t *packet,size_t capacity) {
    if(!packet || !image || capacity!=64 || count!=384 || page>=7)return KS_UNEXPECTED;
    memset(packet,0,64);packet[0]=0x0c;
    packet[2]=0x80;packet[3]=1;packet[4]=(uint8_t)page;packet[7]=check(packet,7);
    size_t offset=page*56,bytes=count-offset;
    memcpy(packet+8,image+offset,bytes<56?bytes:56);
    return KS_OK;
}
static int recheck(ks_device *device) {
    if(!device || !device->opened)return KS_DISCONNECTED;
    if(ks_secure())return KS_SECURE;
    int count=0;
    int rc=ks_inventory(&count);if(rc)return rc;
    uint8_t buf[64]={0};
    rc=read_report(device,0x8f,0,buf);
    if(rc)return rc;
    return ks_model_matches(buf,64)? KS_OK:KS_UNSUPPORTED;
}
static int output(ks_device *d, const uint8_t packet[64]) {
    if(packet[0]!=7 && packet[0]!=12 && packet[0]!=13)return KS_UNSUPPORTED;
    // Only a transient LED sample can be sent during Secure Event Input.
    // Mode and legacy picture saves remain gated, as do all key listeners.
    if(packet[0]!=0x0d && ks_secure())return KS_SECURE;
    IOReturn r=IOHIDDeviceSetReport(d->ref,kIOHIDReportTypeFeature,0,packet,64);
    if(r!=kIOReturnSuccess && packet[0]==0x0d)return map_error(r);
    return r==kIOReturnSuccess ? KS_OK:KS_WRITE_FAILED;
}
// Command 0x0d is distinct from backlight MODE 0x0d. Only send the vendor's
// transient vertical bar samples, never arbitrary RGB or arbitrary amplitudes.
// The visual matrix is 23 columns, bottom-up. x=15,16,17 have a gap on row 3.
int ks_encode_columns(const uint8_t *dark,size_t count,uint8_t *packet,size_t capacity) {
    if(!packet || !dark || capacity!=64 || count!=3)return KS_UNEXPECTED;
    for(unsigned i=0;i<3;i++){
        if(dark[i]>3 && dark[i]!=6 && !(i==1 && dark[i]==5))return KS_UNSUPPORTED;
    }
    memset(packet,0,64);
    packet[0]=0x0d;
    packet[7]=check(packet,7);
    memset(packet+8,6,23);
    for(unsigned i=0;i<3;i++)packet[8+15+i]=(uint8_t)(6-dark[i]);
    return KS_OK;
}
int ks_columns_set(ks_device *device,const uint8_t *expected,size_t length,const uint8_t *dark,size_t count) {
    if(!ks_managed_light(expected,length) || expected[0]!=19)return KS_UNSUPPORTED;
    uint8_t packet[64],current[7];
    int rc=ks_encode_columns(dark,count,packet,sizeof packet);if(rc)return rc;
    if(!device||!device->opened)return KS_UNEXPECTED;
    // A fresh handle already checked the model and USB identity. Never let a
    // packet go to a different effect after a user or a driver changed modes.
    rc=ks_light_read(device,current,sizeof current);if(rc)return rc;
    if(memcmp(current,expected,7))return KS_CANCELLED;
    // v201 clears the previous bars on every third accepted sample. The fourth
    // gives a dropped sample room without saving anything to the picture slot.
    for(unsigned i=0;i<4;i++){
        if(i)usleep(25000);
        rc=output(device,packet);if(rc)return rc;
    }
    return KS_OK;
}
int ks_light_set(ks_device *device,const uint8_t *expected,const uint8_t *target,size_t count,const uint8_t *initial,size_t initial_len) {
    // Accept the keyboard's existing preset on entry. The only presentation
    // output is still mode 19, option 4. Ice is for legacy recovery only.
    if(!observed_light(expected,count)||!ks_managed_light(target,count))return KS_UNSUPPORTED;
    if(target[0]==19) {
        uint8_t sample[64];
        if(ks_encode_columns(initial,initial_len,sample,64))return KS_UNSUPPORTED;
    } else if(initial_len || !ks_managed_light(expected,count) || memcmp(target,original_mode,7))return KS_UNSUPPORTED;
    int rc=recheck(device);if(rc)return rc;
    uint8_t current[7],packet[64];
    rc=ks_light_read(device,current,sizeof current);if(rc)return rc;
    if(memcmp(current,expected,7))return KS_CANCELLED;
    if(!memcmp(current,target,7))return KS_OK;
    rc=ks_encode_light(target,count,packet,sizeof packet);if(rc)return rc;
    rc=output(device,packet);if(rc)return rc;
    // The controller temporarily stops responding during a mode save. A
    // request at 140 ms stalled this v201 device until it was replugged.
    // Allow the store to finish before both readback and the first sample.
    usleep(target[0]==19 ? 2400000 : 1600000);
    rc=ks_light_read(device,current,sizeof current);
    if(rc || memcmp(current,target,7))return KS_WRITE_FAILED;
    if(target[0]==19) {
        // Prime directly to the chosen idle state to avoid a false all-source
        // flash on launch. This changes only the temporary column sample.
        if(ks_columns_set(device,target,7,initial,initial_len))return KS_WRITE_FAILED;
    }
    return KS_OK;
}
int ks_restore_factory_picture(ks_device *device,const uint8_t *expectedLight,const uint8_t *expected,size_t count) {
    // Recovery only. The only payload this transfer can ever send is the
    // verified 1056 v201 factory slot. No caller supplies an output buffer.
    if(!expectedLight || memcmp(expectedLight,original_mode,7) || !expected || count!=384)return KS_UNSUPPORTED;
    uint8_t target[384]={0};
    const uint8_t positions[]={9,14,15,21,53,59,65,82};
    for(unsigned i=0;i<sizeof positions;i++){
        target[positions[i]*3+1]=200;
        target[positions[i]*3+2]=200;
    }
    int rc=recheck(device);if(rc)return rc;
    uint8_t params[7],before[384],packet[64],after[384];
    rc=ks_light_read(device,params,sizeof params);if(rc)return rc;
    if(!ks_managed_light(params,7)||!ks_managed_light(expectedLight,7))return KS_UNSUPPORTED;
    if(memcmp(params,expectedLight,7))return KS_CANCELLED;
    rc=ks_picture_read(device,before,sizeof before);if(rc)return rc;
    if(memcmp(before,expected,384))return KS_CANCELLED;
    if(!memcmp(before,target,384))return KS_OK;
    uint8_t checked[7];
    rc=ks_light_read(device,checked,sizeof checked);if(rc)return rc;
    if(memcmp(checked,params,7))return KS_CANCELLED;
    // v201 stores a frame only after receiving page 6. Never replay a failed transfer.
    for(unsigned p=0;p<7;p++){
        rc=ks_encode_page(target,count,p,packet,sizeof packet);
        if(!rc)rc=output(device,packet);
        if(rc)return p ? KS_PARTIAL:rc;
        if(p!=6)usleep(120000);
    }
    usleep(2200000);
    rc=ks_picture_read(device,after,sizeof after);
    if(rc || memcmp(after,target,384))return KS_WRITE_FAILED;
    rc=ks_light_read(device,checked,sizeof checked);if(rc || memcmp(checked,params,7))return KS_WRITE_FAILED;
    return KS_OK;
}

// Nonexclusive application launcher. The only elements added to these input
// queues are Print Screen, Scroll Lock and Pause from one recognised MK870.
// There is no input report callback, key remapping, event tap or output report.
#include <IOKit/hid/IOHIDQueue.h>

int ks_shortcut_column(unsigned page,unsigned usage) {
    return page==0x07 && usage>=0x46 && usage<=0x48 ? (int)(usage-0x46) : -1;
}
typedef struct {
    IOHIDDeviceRef device;
    IOHIDQueueRef queue;
    struct ks_shortcuts *owner;
    int source;
} ks_shortcut_interface;
struct ks_shortcuts {
    ks_shortcut_handler callback;
    void *context;
    uint64_t primary;
    uint64_t started;
    int detached;
    int paused;
    ks_shortcut_interface interfaces[2];
};

static void shortcut_values(void *ctx,IOReturn reason,void *sender) {
    (void)sender;
    ks_shortcut_interface *i=(ks_shortcut_interface *)ctx;
    if (!i || !i->queue || !i->owner) return;
    ks_shortcuts *w=i->owner;
    if(reason!=kIOReturnSuccess){ w->detached=1; return; }
    if(w->detached || w->paused || !w->callback)return;
    if(ks_secure()){ks_shortcut_protect(w,1);return;}
    IOHIDValueRef event;
    while((event=IOHIDQueueCopyNextValueWithTimeout(i->queue,0.0))) {
        if(IOHIDValueGetTimeStamp(event)<w->started){CFRelease(event);continue;}
        IOHIDElementRef el=IOHIDValueGetElement(event);
        int column=el ? ks_shortcut_column(IOHIDElementGetUsagePage(el),IOHIDElementGetUsage(el)) : -1;
        if(column>=0 && !ks_secure()){
            const int pressed=IOHIDValueGetIntegerValue(event)!=0;
            // The Swift receiver only updates a latch here. All changes to
            // listener lifetime are made separately on this same run loop.
            w->callback(w->context,column,pressed,i->source);
        }
        CFRelease(event);
    }
}
static void shortcut_removed(void *ctx,IOReturn result,void *sender) {
    (void)result; (void)sender;
    ks_shortcut_interface *i=(ks_shortcut_interface *)ctx;
    if(i && i->owner)i->owner->detached=1;
}
static CFArrayRef shortcut_elements(IOHIDDeviceRef d,int usage) {
    const int page=0x07;
    CFNumberRef p=CFNumberCreate(NULL,kCFNumberIntType,&page);
    CFNumberRef u=CFNumberCreate(NULL,kCFNumberIntType,&usage);
    if(!p || !u){ if(p)CFRelease(p); if(u)CFRelease(u); return NULL; }
    const void *keys[]={CFSTR(kIOHIDElementUsagePageKey),CFSTR(kIOHIDElementUsageKey)};
    const void *values[]={p,u};
    CFDictionaryRef query=CFDictionaryCreate(NULL,keys,values,2,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CFArrayRef list=query ? IOHIDDeviceCopyMatchingElements(d,query,kIOHIDOptionsTypeNone) : NULL;
    if(query)CFRelease(query);
    CFRelease(p); CFRelease(u);
    return list;
}
static IOHIDDeviceRef secondary_keyboard(int location) {
    io_iterator_t it=0;
    if(IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching("IOHIDDevice"),&it))return NULL;
    io_service_t s;IOHIDDeviceRef found=NULL;
    while((s=IOIteratorNext(it))) {
        IOHIDDeviceRef d=IOHIDDeviceCreate(NULL,s);
        IOObjectRelease(s);
        if(!d)continue;
        char manufacturer[64],product[64],transport[64];
        if(num(d,CFSTR("LocationID"))==location && num(d,CFSTR("PrimaryUsagePage"))==12 &&
           num(d,CFSTR("PrimaryUsage"))==1 && num(d,CFSTR("MaxFeatureReportSize"))==1 &&
           num(d,CFSTR("MaxInputReportSize"))==16 &&
           num(d,CFSTR("VendorID"))==0x05ac && num(d,CFSTR("ProductID"))==0x024f &&
           num(d,CFSTR("VersionNumber"))==0x0201 &&
           !strcmp(str_property(d,CFSTR("Product"),product),"Gaming Keyboard") &&
           !strcmp(str_property(d,CFSTR("Manufacturer"),manufacturer),"Royuan") &&
           !strcmp(str_property(d,CFSTR("Transport"),transport),"USB")) {
            if(found){ CFRelease(d); CFRelease(found); found=NULL; break; }
            found=d;
        } else CFRelease(d);
    }
    IOObjectRelease(it);
    return found;
}
static int attach_shortcuts(ks_shortcuts *watcher,IOHIDDeviceRef d,int index) {
    if(ks_secure())return KS_SECURE;
    IOReturn status=IOHIDDeviceOpen(d,kIOHIDOptionsTypeNone);
    if(status!=kIOReturnSuccess)return map_error(status);
    ks_shortcut_interface *i=&watcher->interfaces[index];
    i->device=(IOHIDDeviceRef)CFRetain(d);
    i->owner=watcher;
    i->source=index;
    i->queue=IOHIDQueueCreate(kCFAllocatorDefault,d,24,kIOHIDOptionsTypeNone);
    if(!i->queue)return KS_TRANSPORT;
    unsigned mask=0;
    for(int col=0;col<3;col++){
        CFArrayRef list=shortcut_elements(d,0x46+col);
        if(!list)continue;
        for(CFIndex j=0;j<CFArrayGetCount(list);j++){
            IOHIDElementRef el=(IOHIDElementRef)CFArrayGetValueAtIndex(list,j);
            if(IOHIDElementGetType(el)!=kIOHIDElementTypeInput_Button ||
               ks_shortcut_column(IOHIDElementGetUsagePage(el),IOHIDElementGetUsage(el))!=col ||
               IOHIDElementGetReportID(el)!=(unsigned)index)continue;
            IOHIDQueueAddElement(i->queue,el);
            if(IOHIDQueueContainsElement(i->queue,el))mask|=1u<<col;
        }
        CFRelease(list);
    }
    if(mask!=7)return KS_UNSUPPORTED;
    IOHIDDeviceRegisterRemovalCallback(d,shortcut_removed,i);
    IOHIDDeviceScheduleWithRunLoop(d,CFRunLoopGetMain(),kCFRunLoopCommonModes);
    IOHIDQueueRegisterValueAvailableCallback(i->queue,shortcut_values,i);
    IOHIDQueueScheduleWithRunLoop(i->queue,CFRunLoopGetMain(),kCFRunLoopCommonModes);
    IOHIDQueueStart(i->queue);
    return KS_OK;
}
// The main run loop owns both queues. Leave user mappings intact, suspend
// delivery and exclude events from the protected interval on resumption.
void ks_shortcut_protect(ks_shortcuts *w, int blocked) {
    if(!w || w->detached || !pthread_main_np())return;
    if(blocked && !w->paused) {
        w->paused=1;
        for(int n=0;n<2;n++){
            IOHIDQueueRef q=w->interfaces[n].queue;
            if(q)IOHIDQueueStop(q);
        }
    } else if(!blocked && w->paused && !ks_secure()) {
        w->started=mach_absolute_time();
        w->paused=0;
        for(int n=0;n<2;n++){
            IOHIDQueueRef q=w->interfaces[n].queue;
            if(q)IOHIDQueueStart(q);
        }
    }
}
void ks_shortcut_close(ks_shortcuts *w) {
    if(!w)return;
    w->callback=NULL;
    for(int n=0;n<2;n++){
        ks_shortcut_interface *i=&w->interfaces[n];
        i->owner=NULL;
        if(i->queue){
            IOHIDQueueStop(i->queue);
            IOHIDQueueUnscheduleFromRunLoop(i->queue,CFRunLoopGetMain(),kCFRunLoopCommonModes);
            CFRelease(i->queue);i->queue=NULL;
        }
        if(i->device){
            IOHIDDeviceUnscheduleFromRunLoop(i->device,CFRunLoopGetMain(),kCFRunLoopCommonModes);
            IOHIDDeviceClose(i->device,kIOHIDOptionsTypeNone);
            CFRelease(i->device);i->device=NULL;
        }
    }
    free(w);
}
uint32_t ks_shortcut_location(ks_shortcuts *w) {
    if(!w || w->detached || !w->interfaces[0].device)return 0;
    int value=num(w->interfaces[0].device,CFSTR("LocationID"));
    return value==-1 ? 0 : (uint32_t)value;
}
int ks_shortcut_check(ks_shortcuts *w) {
    if(!w || w->detached)return KS_DISCONNECTED;
    if(ks_secure())return KS_SECURE;
    if(w->paused)ks_shortcut_protect(w,0);
    uint64_t identity=0;
    int rc=ks_registry_id(&identity);
    if(rc)return rc;
    return identity==w->primary ? KS_OK:KS_DISCONNECTED;
}
int ks_shortcut_open(ks_shortcuts **out,ks_shortcut_handler callback,void *context) {
    if(!out || !callback || !pthread_main_np())return KS_UNEXPECTED;
    *out=NULL;
    if(ks_secure())return KS_SECURE;
    int count=0;
    IOHIDDeviceRef d=NULL;
    int rc=enumerate(&count,&d);
    if(rc)return rc;
    ks_shortcuts *w=calloc(1,sizeof(*w));
    if(!w){ CFRelease(d); return KS_TRANSPORT; }
    int location=num(d,CFSTR("LocationID"));
    if(!location || location==-1 ||
       IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(d),&w->primary) || !w->primary){
        CFRelease(d); free(w); return KS_UNSUPPORTED;
    }
    IOHIDDeviceRef aux=secondary_keyboard(location);
    w->callback=callback;w->context=context;w->started=mach_absolute_time();
    rc=attach_shortcuts(w,d,0);
    if(rc==KS_OK && aux)rc=attach_shortcuts(w,aux,1);
    if(aux)CFRelease(aux);
    CFRelease(d);
    if(rc!=KS_OK){ ks_shortcut_close(w);return rc; }
    *out=w;
    return KS_OK;
}
