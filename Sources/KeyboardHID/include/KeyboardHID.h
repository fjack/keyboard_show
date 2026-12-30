#ifndef KEYBOARD_HID_H
#define KEYBOARD_HID_H
#include <stdint.h>
#include <stddef.h>

typedef struct ks_device ks_device;
enum {
    KS_OK=0, KS_DISCONNECTED, KS_MULTIPLE, KS_BUSY, KS_SECURE, KS_DENIED, KS_TRANSPORT,
    KS_UNEXPECTED, KS_UNSUPPORTED, KS_CANCELLED, KS_WRITE_FAILED, KS_PARTIAL
};
int ks_secure(void);
int ks_inventory(int *matched);
int ks_registry_id(uint64_t *registryID);
int ks_open(ks_device **device, uint64_t *registryID);
uint32_t ks_location(ks_device *device);
void ks_close(ks_device *device);
int ks_light_read(ks_device *device, uint8_t *dst, size_t count);
int ks_board_read(ks_device *device, uint8_t *light, size_t light_count, uint8_t *picture, size_t picture_count);
int ks_picture_read(ks_device *device, uint8_t *dst, size_t count);
int ks_matches(int vendor,int product,int version,int feature,int page,int usage,
               const char *manufacturer,const char *title,const char *transport);
int ks_model_matches(const uint8_t *reply,size_t count);
int ks_light_set(ks_device *device,const uint8_t *expected,const uint8_t *target,size_t count,const uint8_t *initial,size_t initial_len);
int ks_restore_factory_picture(ks_device *device,const uint8_t *expectedLight,const uint8_t *expected,size_t count);
int ks_encode_light(const uint8_t *params,size_t count,uint8_t *packet,size_t capacity);
int ks_encode_page(const uint8_t *image,size_t count,unsigned page,uint8_t *packet,size_t capacity);
// Dark rows per column. 0...3 for navigation, 5 (middle only) or 6 for arrow standby.
int ks_encode_columns(const uint8_t *dark,size_t count,uint8_t *packet,size_t capacity);
int ks_columns_set(ks_device *device,const uint8_t *expected,size_t length,const uint8_t *dark,size_t count);
int ks_managed_light(const uint8_t *v,size_t count);
// Application shortcuts use a separate, nonexclusive queue with exactly the
// three navigation-top HID elements. It never reads raw keyboard reports.
typedef struct ks_shortcuts ks_shortcuts;
typedef void (*ks_shortcut_handler)(void *context,int column,int down,int source);
int ks_shortcut_column(unsigned page, unsigned usage);
int ks_shortcut_open(ks_shortcuts **out, ks_shortcut_handler callback, void *context);
uint32_t ks_shortcut_location(ks_shortcuts *watcher);
int ks_shortcut_check(ks_shortcuts *watcher);
void ks_shortcut_protect(ks_shortcuts *watcher, int blocked);
void ks_shortcut_close(ks_shortcuts *watcher);
#endif
