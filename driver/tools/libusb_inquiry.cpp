// Root-only path that needs no dext: libusb captures the USB device away from
// the mass-storage driver, then the protocol library speaks bulk-only transport.
#include "ds620/scanner.hpp"

#include <libusb.h>

#include <cstdio>

namespace {

constexpr uint16_t kVendor = 0x04f9;
constexpr uint16_t kProduct = 0x60e0;

class LibusbTransport : public ds620::Transport {
public:
    ~LibusbTransport() override {
        if (handle_ != nullptr) {
            libusb_release_interface(handle_, 0);
            libusb_close(handle_);
        }
        if (ctx_ != nullptr) {
            libusb_exit(ctx_);
        }
    }

    bool open() {
        if (libusb_init(&ctx_) != 0) {
            return false;
        }
        handle_ = libusb_open_device_with_vid_pid(ctx_, kVendor, kProduct);
        if (handle_ == nullptr) {
            std::fprintf(stderr, "open: scanner not found or not permitted (run with sudo)\n");
            return false;
        }
        int detach = libusb_detach_kernel_driver(handle_, 0);
        if (detach != 0) {
            std::fprintf(stderr, "detach: %s\n", libusb_error_name(detach));
        }
        libusb_device* device = libusb_get_device(handle_);
        libusb_config_descriptor* config = nullptr;
        if (libusb_get_active_config_descriptor(device, &config) != 0) {
            return false;
        }
        const libusb_interface_descriptor& iface = config->interface[0].altsetting[0];
        for (int i = 0; i < iface.bNumEndpoints; ++i) {
            const libusb_endpoint_descriptor& ep = iface.endpoint[i];
            if ((ep.bmAttributes & 3) != LIBUSB_TRANSFER_TYPE_BULK) {
                continue;
            }
            ((ep.bEndpointAddress & LIBUSB_ENDPOINT_IN) ? in_ : out_) = ep.bEndpointAddress;
        }
        libusb_free_config_descriptor(config);
        int rc = libusb_claim_interface(handle_, 0);
        if (rc != 0) {
            std::fprintf(stderr, "claim: %s\n", libusb_error_name(rc));
            return false;
        }
        return in_ != 0 && out_ != 0;
    }

    ds620::Error bulkOut(const uint8_t* data, uint32_t length, uint32_t timeoutMs, uint32_t& transferred) override {
        return transfer(out_, const_cast<uint8_t*>(data), length, timeoutMs, transferred);
    }
    ds620::Error bulkIn(uint8_t* data, uint32_t length, uint32_t timeoutMs, uint32_t& transferred) override {
        return transfer(in_, data, length, timeoutMs, transferred);
    }
    ds620::Error abort() override {
        libusb_clear_halt(handle_, in_);
        libusb_clear_halt(handle_, out_);
        return ds620::Error::Ok;
    }

private:
    ds620::Error transfer(uint8_t endpoint, uint8_t* data, uint32_t length, uint32_t timeoutMs, uint32_t& transferred) {
        int moved = 0;
        int rc = libusb_bulk_transfer(handle_, endpoint, data, static_cast<int>(length), &moved, timeoutMs);
        transferred = static_cast<uint32_t>(moved);
        if (rc != 0 && rc != LIBUSB_ERROR_OVERFLOW) {
            std::fprintf(stderr, "bulk 0x%02x: %s\n", endpoint, libusb_error_name(rc));
            return ds620::Error::Transport;
        }
        return ds620::Error::Ok;
    }

    libusb_context* ctx_ = nullptr;
    libusb_device_handle* handle_ = nullptr;
    uint8_t in_ = 0;
    uint8_t out_ = 0;
};

}  // namespace

int main() {
    LibusbTransport transport;
    if (!transport.open()) {
        return 1;
    }
    ds620::Scanner scanner(transport);
    ds620::Identity identity{};
    ds620::Error error = scanner.inquiry(identity);
    if (error != ds620::Error::Ok) {
        std::fprintf(stderr, "inquiry failed (%d)\n", static_cast<int>(error));
        return 1;
    }
    std::printf("vendor: %s\nproduct: %s\nrevision: %s\ntype: %u\n", identity.vendor, identity.product,
                identity.revision, identity.peripheralType);
    return 0;
}
