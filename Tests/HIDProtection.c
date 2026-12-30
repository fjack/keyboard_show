// Offline only. The production adapter is built into this test against
// synthetic Feature reports. No physical device or security setting is used.
#include <assert.h>
#include <Carbon/Carbon.h>
#include <IOKit/hid/IOHIDManager.h>
#include <IOKit/hid/IOHIDQueue.h>
#include <stdio.h>
#include <string.h>

static int protected_input = 1, rejected, samples, stops, starts;
static const uint8_t live[] = {19,2,4,4,255,255,255};
static IOReturn fake_set(IOHIDDeviceRef device, IOHIDReportType type, CFIndex rid,
                         const uint8_t *data, CFIndex size) {
    assert(device && type==kIOHIDReportTypeFeature && rid==0 && size==64);
    if(data[0]==0x0d) {
        if(rejected)return kIOReturnNotPermitted;
        samples++;
    } else assert(data[0]==0x87);
    return kIOReturnSuccess;
}
static IOReturn fake_get(IOHIDDeviceRef device, IOHIDReportType type, CFIndex rid,
                         uint8_t *data, CFIndex *size) {
    assert(device && type==kIOHIDReportTypeFeature && rid==0 && *size==64);
    memset(data,0,64);
    data[0]=0x87;
    memcpy(data+1,live,sizeof live);
    return kIOReturnSuccess;
}
static void stop_queue(IOHIDQueueRef queue){assert(queue);stops++;}
static void start_queue(IOHIDQueueRef queue){assert(queue);starts++;}
static IOHIDValueRef no_dequeue(IOHIDQueueRef queue, CFTimeInterval timeout){
    (void)queue;(void)timeout;
    assert(0 && "protected input must not be dequeued");
    return NULL;
}
#define IsSecureEventInputEnabled() protected_input
#define IOHIDDeviceSetReport fake_set
#define IOHIDDeviceGetReport fake_get
#define IOHIDQueueStop stop_queue
#define IOHIDQueueStart start_queue
#define IOHIDQueueCopyNextValueWithTimeout no_dequeue
#include "../Sources/KeyboardHID/MK870.c"

static void no_key(void *ctx,int col,int pressed,int source) {
    (void)ctx;(void)col;(void)pressed;(void)source;
    assert(0 && "unexpected key");
}
int main(void) {
    ks_device board={0};
    board.opened=1;
    board.ref=(IOHIDDeviceRef)&board;
    ks_shortcuts *observer=NULL;
    assert(ks_shortcut_open(&observer,no_key,NULL)==KS_SECURE && !observer);
    ks_shortcuts fake={0};
    fake.callback=no_key;
    fake.interfaces[0].owner=&fake;
    fake.interfaces[0].queue=(IOHIDQueueRef)&fake.interfaces[0];
    fake.interfaces[1].queue=(IOHIDQueueRef)&fake.interfaces[1];
    shortcut_values(&fake.interfaces[0],kIOReturnSuccess,NULL);
    assert(fake.paused);
    shortcut_values(&fake.interfaces[0],kIOReturnSuccess,NULL);
    ks_shortcut_protect(&fake,1);
    ks_shortcut_protect(&fake,0);
    assert(fake.paused && stops==2 && starts==0 && ks_shortcut_check(&fake)==KS_SECURE);
    const uint8_t levels[][3]={{3,3,3},{0,3,3},{3,3,3},{0,0,3},{0,0,0},{3,0,0},{3,3,3}};
    for(unsigned i=0;i<sizeof(levels)/sizeof(levels[0]);i++)
        assert(ks_columns_set(&board,live,7,levels[i],3)==KS_OK);
    assert(samples==28 && !starts);
    uint8_t different[]={19,2,3,4,255,255,255};
    assert(ks_columns_set(&board,different,7,levels[1],3)==KS_CANCELLED);
    assert(ks_light_set(&board,live,different,7,levels[0],3)==KS_SECURE);
    uint8_t packet[64]={7};
    assert(output(&board,packet)==KS_SECURE);
    packet[0]=12;
    assert(output(&board,packet)==KS_SECURE);
    rejected=1;
    assert(ks_columns_set(&board,live,7,levels[1],3)==KS_SECURE);
    assert(samples==28);
    protected_input=0;
    ks_shortcut_protect(&fake,0);
    ks_shortcut_protect(&fake,0);
    assert(!fake.paused && starts==2 && fake.started!=0);
    assert(ks_columns_set(&board,live,7,levels[0],3)==KS_DENIED);
    rejected=0;
    assert(ks_columns_set(&board,live,7,levels[0],3)==KS_OK && samples==32);
    puts("PASS  protected input: both queues paused, 7 temporary groups, no mode or picture writes, denial and resume");
    return 0;
}
