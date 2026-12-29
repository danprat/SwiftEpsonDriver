#include "usb_probe.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

struct SwiftEpsonUSBHandle {
    IOUSBInterfaceInterface300 **interface;
    UInt8 out_pipe;
    UInt8 in_pipe;
    int has_in_pipe;
    size_t bytes_since_drain;
};

static void set_err(char *buf, size_t len, const char *msg) {
    if (buf && len > 0) {
        snprintf(buf, len, "%s", msg ? msg : "unknown error");
    }
}

static int32_t read_u16_prop(io_service_t service, CFStringRef key, uint16_t *out) {
    CFTypeRef ref = IORegistryEntryCreateCFProperty(service, key, kCFAllocatorDefault, 0);
    if (!ref) return 0;
    int32_t ok = 0;
    if (CFGetTypeID(ref) == CFNumberGetTypeID()) {
        int val = 0;
        if (CFNumberGetValue((CFNumberRef)ref, kCFNumberIntType, &val)) {
            *out = (uint16_t)(val & 0xFFFF);
            ok = 1;
        }
    }
    CFRelease(ref);
    return ok;
}

static int32_t read_string_prop(io_service_t service, CFStringRef key, char *out, size_t out_len) {
    if (!out || out_len == 0) return 0;
    out[0] = '\0';
    CFTypeRef ref = IORegistryEntryCreateCFProperty(service, key, kCFAllocatorDefault, 0);
    if (!ref) return 0;
    int32_t ok = 0;
    if (CFGetTypeID(ref) == CFStringGetTypeID()) {
        if (CFStringGetCString((CFStringRef)ref, out, (CFIndex)out_len, kCFStringEncodingUTF8)) {
            ok = 1;
        }
    }
    CFRelease(ref);
    return ok;
}

SwiftEpsonUSBProbeRawResult swiftepson_usb_probe_epson(uint16_t vendor_id, uint16_t product_id) {
    SwiftEpsonUSBProbeRawResult result;
    memset(&result, 0, sizeof(result));
    result.device_id_status = -1;
    result.port_status_status = -1;
    result.open_status = -1;

    CFMutableDictionaryRef matching = IOServiceMatching(kIOUSBDeviceClassName);
    if (!matching) {
        return result;
    }

    io_iterator_t iterator = 0;
    kern_return_t kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator);
    if (kr != KERN_SUCCESS || iterator == 0) {
        return result;
    }

    io_service_t target = 0;
    io_service_t service = 0;
    while ((service = IOIteratorNext(iterator)) != 0) {
        uint16_t vid = 0, pid = 0;
        if (read_u16_prop(service, CFSTR(kUSBVendorID), &vid) && vid == vendor_id) {
            if (product_id == 0 || (read_u16_prop(service, CFSTR(kUSBProductID), &pid) && pid == product_id)) {
                target = service;
                break;
            }
        }
        IOObjectRelease(service);
    }
    IOObjectRelease(iterator);

    if (target == 0) {
        return result;
    }
    result.found = 1;

    IOCFPlugInInterface **plugIn = NULL;
    SInt32 score = 0;
    kr = IOCreatePlugInInterfaceForService(
        target,
        kIOUSBDeviceUserClientTypeID,
        kIOCFPlugInInterfaceID,
        &plugIn,
        &score
    );
    IOObjectRelease(target);

    if (kr != KERN_SUCCESS || plugIn == NULL) {
        result.open_status = (int32_t)kr;
        return result;
    }

    IOUSBDeviceInterface **dev = NULL;
    HRESULT hr = (*plugIn)->QueryInterface(
        plugIn,
        CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID),
        (LPVOID *)&dev
    );
    (*plugIn)->Release(plugIn);

    if (hr != S_OK || dev == NULL) {
        result.open_status = (int32_t)hr;
        return result;
    }

    result.open_status = (int32_t)(*dev)->USBDeviceOpen(dev);

    // USB Printer Class: GET_DEVICE_ID (bmRequestType=0xA1, bRequest=0x00, wValue=0, wIndex=0)
    uint8_t id_buf[1024];
    memset(id_buf, 0, sizeof(id_buf));
    IOUSBDevRequest req;
    memset(&req, 0, sizeof(req));
    req.bmRequestType = USBmakebmRequestType(kUSBIn, kUSBClass, kUSBInterface);
    req.bRequest = 0x00;
    req.wValue = 0;
    req.wIndex = 0;
    req.wLength = sizeof(id_buf) - 1;
    req.pData = id_buf;
    req.wLenDone = 0;

    IOReturn id_kr = (*dev)->DeviceRequest(dev, &req);
    result.device_id_status = (int32_t)id_kr;
    if (id_kr == kIOReturnSuccess && req.wLenDone >= 2) {
        uint16_t declared = (uint16_t)(((uint16_t)id_buf[0] << 8) | id_buf[1]);
        size_t avail = (size_t)(req.wLenDone - 2);
        size_t copy_len = avail;
        if (declared >= 2 && (size_t)(declared - 2) < copy_len) {
            copy_len = (size_t)(declared - 2);
        }
        if (copy_len >= sizeof(result.device_id)) {
            copy_len = sizeof(result.device_id) - 1;
        }
        memcpy(result.device_id, id_buf + 2, copy_len);
        result.device_id[copy_len] = '\0';
    }

    // USB Printer Class: GET_PORT_STATUS (bmRequestType=0xA1, bRequest=0x01, wValue=0, wIndex=0)
    uint8_t status_byte = 0;
    memset(&req, 0, sizeof(req));
    req.bmRequestType = USBmakebmRequestType(kUSBIn, kUSBClass, kUSBInterface);
    req.bRequest = 0x01;
    req.wValue = 0;
    req.wIndex = 0;
    req.wLength = 1;
    req.pData = &status_byte;
    req.wLenDone = 0;

    IOReturn st_kr = (*dev)->DeviceRequest(dev, &req);
    result.port_status_status = (int32_t)st_kr;
    if (st_kr == kIOReturnSuccess && req.wLenDone == 1) {
        result.port_status_byte = status_byte;
    }

    if (result.open_status == kIOReturnSuccess) {
        (*dev)->USBDeviceClose(dev);
    }
    (*dev)->Release(dev);

    return result;
}

static io_service_t find_printer_interface_service(
    uint16_t vendor_id,
    uint16_t product_id,
    const char *serial_or_null
) {
    // Query IOUSBInterface objects directly (works cleanly on macOS 15 IOUSBHostInterface).
    CFMutableDictionaryRef matching = IOServiceMatching(kIOUSBInterfaceClassName);
    if (!matching) {
        return 0;
    }

    io_iterator_t if_iter = 0;
    kern_return_t kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &if_iter);
    if (kr != KERN_SUCCESS || if_iter == 0) {
        return 0;
    }

    io_service_t fallback_iface = 0;
    io_service_t iface_service = 0;
    while ((iface_service = IOIteratorNext(if_iter)) != 0) {
        uint16_t vid = 0, pid = 0, if_class = 0, if_subclass = 0;
        if (!read_u16_prop(iface_service, CFSTR(kUSBVendorID), &vid) || vid != vendor_id) {
            IOObjectRelease(iface_service);
            continue;
        }
        if (product_id != 0 && (!read_u16_prop(iface_service, CFSTR(kUSBProductID), &pid) || pid != product_id)) {
            IOObjectRelease(iface_service);
            continue;
        }
        if (!read_u16_prop(iface_service, CFSTR("bInterfaceClass"), &if_class) || if_class != 7) {
            IOObjectRelease(iface_service);
            continue;
        }
        if (read_u16_prop(iface_service, CFSTR("bInterfaceSubClass"), &if_subclass) && if_subclass != 1) {
            IOObjectRelease(iface_service);
            continue;
        }

        if (serial_or_null && serial_or_null[0] != '\0') {
            char serial_buf[256];
            int matched = 0;
            if (read_string_prop(iface_service, CFSTR(kUSBSerialNumberString), serial_buf, sizeof(serial_buf))
                && strcasecmp(serial_buf, serial_or_null) == 0) {
                matched = 1;
            } else {
                io_registry_entry_t parent = 0;
                if (IORegistryEntryGetParentEntry(iface_service, kIOServicePlane, &parent) == KERN_SUCCESS && parent != 0) {
                    if (read_string_prop(parent, CFSTR(kUSBSerialNumberString), serial_buf, sizeof(serial_buf))
                        && strcasecmp(serial_buf, serial_or_null) == 0) {
                        matched = 1;
                    }
                    IOObjectRelease(parent);
                }
            }
            if (!matched) {
                // Keep first Epson printer-class interface as fallback if serial string differs/absent on interface.
                if (fallback_iface == 0) {
                    fallback_iface = iface_service;
                } else {
                    IOObjectRelease(iface_service);
                }
                continue;
            }
        }

        if (fallback_iface != 0) {
            IOObjectRelease(fallback_iface);
        }
        IOObjectRelease(if_iter);
        return iface_service;
    }

    IOObjectRelease(if_iter);
    return fallback_iface;
}

int32_t swiftepson_usb_open(
    uint16_t vendor_id,
    uint16_t product_id,
    const char *serial_or_null,
    SwiftEpsonUSBHandle **out_handle,
    char *err_buf,
    size_t err_buf_len
) {
    if (!out_handle) {
        set_err(err_buf, err_buf_len, "out_handle is NULL");
        return -1;
    }
    *out_handle = NULL;

    io_service_t iface_service = find_printer_interface_service(vendor_id, product_id, serial_or_null);
    if (iface_service == 0) {
        set_err(err_buf, err_buf_len, "No matching Epson USB Printer Class interface found");
        return -1;
    }

    IOCFPlugInInterface **plugIn = NULL;
    SInt32 score = 0;
    kern_return_t kr = IOCreatePlugInInterfaceForService(
        iface_service,
        kIOUSBInterfaceUserClientTypeID,
        kIOCFPlugInInterfaceID,
        &plugIn,
        &score
    );
    IOObjectRelease(iface_service);

    if (kr != KERN_SUCCESS || !plugIn) {
        char msg[160];
        snprintf(msg, sizeof(msg), "IOCreatePlugInInterfaceForService failed (0x%08X)", (unsigned)kr);
        set_err(err_buf, err_buf_len, msg);
        return (int32_t)kr;
    }

    IOUSBInterfaceInterface300 **iface = NULL;
    HRESULT hr = (*plugIn)->QueryInterface(
        plugIn,
        CFUUIDGetUUIDBytes(kIOUSBInterfaceInterfaceID300),
        (LPVOID *)&iface
    );
    (*plugIn)->Release(plugIn);

    if (hr != S_OK || !iface) {
        char msg[160];
        snprintf(msg, sizeof(msg), "QueryInterface(IOUSBInterfaceInterface300) failed (0x%08X)", (unsigned)hr);
        set_err(err_buf, err_buf_len, msg);
        return (int32_t)hr;
    }

    // Retry briefly if another process is finishing a transfer.
    IOReturn open_kr = kIOReturnError;
    for (int attempt = 0; attempt < 5; attempt++) {
        open_kr = (*iface)->USBInterfaceOpen(iface);
        if (open_kr == kIOReturnSuccess) {
            break;
        }
        if (open_kr != kIOReturnExclusiveAccess) {
            break;
        }
        usleep(250000);
    }

    if (open_kr != kIOReturnSuccess) {
        (*iface)->Release(iface);
        char msg[160];
        snprintf(msg, sizeof(msg), "USBInterfaceOpen failed (0x%08X)", (unsigned)open_kr);
        set_err(err_buf, err_buf_len, msg);
        return (open_kr == kIOReturnExclusiveAccess) ? -2 : (int32_t)open_kr;
    }

    UInt8 num_endpoints = 0;
    kr = (*iface)->GetNumEndpoints(iface, &num_endpoints);
    if (kr != kIOReturnSuccess) {
        (*iface)->USBInterfaceClose(iface);
        (*iface)->Release(iface);
        set_err(err_buf, err_buf_len, "GetNumEndpoints failed");
        return (int32_t)kr;
    }

    UInt8 out_pipe = 0;
    UInt8 in_pipe = 0;
    int has_out = 0;
    int has_in = 0;

    for (UInt8 pipe_ref = 1; pipe_ref <= num_endpoints; pipe_ref++) {
        UInt8 direction = 0, number = 0, transfer_type = 0, interval = 0;
        UInt16 max_packet = 0;
        if ((*iface)->GetPipeProperties(iface, pipe_ref, &direction, &number, &transfer_type, &max_packet, &interval) == kIOReturnSuccess) {
            if (transfer_type == kUSBBulk) {
                if (direction == kUSBOut && !has_out) {
                    out_pipe = pipe_ref;
                    has_out = 1;
                } else if (direction == kUSBIn && !has_in) {
                    in_pipe = pipe_ref;
                    has_in = 1;
                }
            }
        }
    }

    if (!has_out) {
        (*iface)->USBInterfaceClose(iface);
        (*iface)->Release(iface);
        set_err(err_buf, err_buf_len, "No Bulk OUT endpoint found on printer interface");
        return -1;
    }

    // Clear any leftover endpoint stalls before streaming a new print job.
    (*iface)->ClearPipeStallBothEnds(iface, out_pipe);
    if (has_in) {
        (*iface)->ClearPipeStallBothEnds(iface, in_pipe);
    }

    SwiftEpsonUSBHandle *handle = (SwiftEpsonUSBHandle *)calloc(1, sizeof(SwiftEpsonUSBHandle));
    if (!handle) {
        (*iface)->USBInterfaceClose(iface);
        (*iface)->Release(iface);
        set_err(err_buf, err_buf_len, "Out of memory allocating USB handle");
        return -1;
    }

    handle->interface = iface;
    handle->out_pipe = out_pipe;
    handle->in_pipe = in_pipe;
    handle->has_in_pipe = has_in;
    handle->bytes_since_drain = 0;
    *out_handle = handle;
    return 0;
}

int32_t swiftepson_usb_drain_in(SwiftEpsonUSBHandle *handle, uint32_t timeout_ms) {
    if (!handle || !handle->interface || !handle->has_in_pipe) {
        return 0;
    }

    uint8_t discard[512];
    for (int i = 0; i < 4; i++) {
        UInt32 size = (UInt32)sizeof(discard);
        IOReturn kr = (*handle->interface)->ReadPipeTO(
            handle->interface,
            handle->in_pipe,
            discard,
            &size,
            timeout_ms,
            timeout_ms
        );
        if (kr != kIOReturnSuccess || size == 0) {
            break;
        }
    }
    return 0;
}

int32_t swiftepson_usb_write(
    SwiftEpsonUSBHandle *handle,
    const uint8_t *data,
    size_t length,
    uint32_t no_data_timeout_ms,
    uint32_t completion_timeout_ms,
    char *err_buf,
    size_t err_buf_len
) {
    if (!handle || !handle->interface) {
        set_err(err_buf, err_buf_len, "USB handle is not open");
        return -1;
    }
    if (!data || length == 0) {
        return 0;
    }

    const size_t chunk_limit = 4096;
    const size_t drain_interval = 32768;
    size_t offset = 0;

    while (offset < length) {
        size_t chunk = length - offset;
        if (chunk > chunk_limit) {
            chunk = chunk_limit;
        }

        IOReturn kr = (*handle->interface)->WritePipeTO(
            handle->interface,
            handle->out_pipe,
            (void *)(data + offset),
            (UInt32)chunk,
            no_data_timeout_ms,
            completion_timeout_ms
        );

        if (kr != kIOReturnSuccess) {
            char msg[160];
            snprintf(msg, sizeof(msg), "WritePipeTO failed at offset %zu/%zu (0x%08X)", offset, length, (unsigned)kr);
            set_err(err_buf, err_buf_len, msg);
            return (int32_t)kr;
        }

        offset += chunk;
        handle->bytes_since_drain += chunk;
        if (handle->bytes_since_drain >= drain_interval) {
            swiftepson_usb_drain_in(handle, 20);
            handle->bytes_since_drain = 0;
        }
    }

    swiftepson_usb_drain_in(handle, 20);
    return 0;
}

void swiftepson_usb_close(SwiftEpsonUSBHandle *handle) {
    if (!handle) return;
    if (handle->interface) {
        swiftepson_usb_drain_in(handle, 50);
        (*handle->interface)->USBInterfaceClose(handle->interface);
        (*handle->interface)->Release(handle->interface);
        handle->interface = NULL;
    }
    free(handle);
}
