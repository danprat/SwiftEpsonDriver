#ifndef SWIFTEPSON_USB_PROBE_H
#define SWIFTEPSON_USB_PROBE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int32_t found;
    int32_t device_id_status;
    int32_t port_status_status;
    int32_t open_status;
    uint8_t port_status_byte;
    char device_id[1024];
} SwiftEpsonUSBProbeRawResult;

/// Performs read-only USB Printer Class GET_DEVICE_ID and GET_PORT_STATUS control requests
/// against an Epson USB device (vendorID == 0x04B8) without seizing bulk endpoints.
SwiftEpsonUSBProbeRawResult swiftepson_usb_probe_epson(uint16_t vendor_id, uint16_t product_id);

/// Opaque handle to an opened IOKit USB Printer Class (bInterfaceClass == 7) bulk interface.
typedef struct SwiftEpsonUSBHandle SwiftEpsonUSBHandle;

/// Opens the matching Epson USB Printer Class bulk interface (retrying briefly on exclusive access).
/// Returns 0 on success, -1 if no matching printer was found, -2 if busy/exclusive access, or IOReturn code.
int32_t swiftepson_usb_open(
    uint16_t vendor_id,
    uint16_t product_id,
    const char *serial_or_null,
    SwiftEpsonUSBHandle **out_handle,
    char *err_buf,
    size_t err_buf_len
);

/// Drains pending bytes from the Bulk IN status endpoint with a short timeout (non-fatal).
int32_t swiftepson_usb_drain_in(SwiftEpsonUSBHandle *handle, uint32_t timeout_ms);

/// Writes `length` bytes in 4096-byte chunks over Bulk OUT, periodically draining Bulk IN.
/// Returns 0 on success or an IOReturn error code.
int32_t swiftepson_usb_write(
    SwiftEpsonUSBHandle *handle,
    const uint8_t *data,
    size_t length,
    uint32_t no_data_timeout_ms,
    uint32_t completion_timeout_ms,
    char *err_buf,
    size_t err_buf_len
);

/// Briefly drains Bulk IN, closes the interface, releases COM handles, and frees memory.
void swiftepson_usb_close(SwiftEpsonUSBHandle *handle);

#ifdef __cplusplus
}
#endif

#endif
