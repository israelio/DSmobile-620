#include <cstdlib>
#include <cstdio>
#include <cstring>
#include "dext_transport.hpp"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOReturn.h>

namespace ds620 {
namespace {

constexpr uint32_t kBulkOut = 0;
constexpr uint32_t kBulkIn = 1;
constexpr uint32_t kAbort = 2;

Error map(kern_return_t result) {
    return result == KERN_SUCCESS ? Error::Ok : Error::Transport;
}

}  // namespace

DextTransport::DextTransport() : connection_(0), open_(false), openFailure_(OpenFailure::None) {}

DextTransport::~DextTransport() { close(); }

bool DextTransport::open() {
    close();
    openFailure_ = OpenFailure::Absent;
    CFMutableDictionaryRef matching = IOServiceMatching("IOUserService");
    if (matching == nullptr) {
        return false;
    }
    CFDictionarySetValue(matching, CFSTR("IOUserServerName"), CFSTR("com.ohadisraeli.ds620.driver"));
    io_iterator_t iterator = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) != KERN_SUCCESS) {
        return false;
    }
    io_connect_t connection = 0;
    kern_return_t result = kIOReturnNotFound;
    bool found = false;
    while (io_service_t service = IOIteratorNext(iterator)) {
        io_name_t className = {};
        IOObjectGetClass(service, className);
        CFTypeRef ownClass = IORegistryEntryCreateCFProperty(service, CFSTR("IOUserClass"), kCFAllocatorDefault, 0);
        const bool ours = ownClass != nullptr && CFGetTypeID(ownClass) == CFStringGetTypeID() &&
                          CFStringCompare(static_cast<CFStringRef>(ownClass), CFSTR("DS620Driver"), 0) == kCFCompareEqualTo;
        if (ownClass != nullptr) {
            CFRelease(ownClass);
        }
        if (!ours || std::strcmp(className, "IOUserService") != 0) {
            IOObjectRelease(service);
            continue;
        }
        found = true;
        io_name_t parentName = {};
        io_registry_entry_t parent = IO_OBJECT_NULL;
        if (IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent) == KERN_SUCCESS) {
            IOObjectGetClass(parent, parentName);
            IOObjectRelease(parent);
        }
        uint64_t entryID = 0;
        IORegistryEntryGetRegistryEntryID(service, &entryID);
        CFTypeRef personality = IORegistryEntryCreateCFProperty(service, CFSTR("IOMatchedPersonality"), kCFAllocatorDefault, 0);
        CFTypeRef provider = personality ? CFDictionaryGetValue(static_cast<CFDictionaryRef>(personality), CFSTR("IOProviderClass")) : nullptr;
        char providerName[64] = "?";
        if (provider) CFStringGetCString(static_cast<CFStringRef>(provider), providerName, sizeof providerName, kCFStringEncodingUTF8);
        if (personality) CFRelease(personality);
        result = IOServiceOpen(service, mach_task_self(), 0, &connection);
        IOObjectRelease(service);
        if (result == KERN_SUCCESS) {
            break;
        }
    }
    IOObjectRelease(iterator);
    if (!found) {
        return false;
    }
    if (result != KERN_SUCCESS) {
        openFailure_ = result == kIOReturnNotPermitted ? OpenFailure::NotPermitted : OpenFailure::Absent;
        return false;
    }
    connection_ = connection;
    open_ = true;
    openFailure_ = OpenFailure::None;
    return true;
}

void DextTransport::close() {
    if (!open_) {
        return;
    }
    IOServiceClose(connection_);
    connection_ = 0;
    open_ = false;
}

Error DextTransport::bulkOut(const uint8_t* data, uint32_t length, uint32_t timeoutMs, uint32_t& transferred) {
    if (!open_ || (data == nullptr && length > 0)) {
        return Error::Argument;
    }
    uint64_t input = timeoutMs;
    uint64_t output = 0;
    uint32_t outputCount = 1;
    kern_return_t result = IOConnectCallMethod(connection_, kBulkOut, &input, 1, data, length, &output, &outputCount,
                                                nullptr, nullptr);
    if (result != KERN_SUCCESS || outputCount != 1 || output > length) {
        if (std::getenv("DS620_DEBUG")) std::fprintf(stderr, "bulkOut kr=0x%x\n", result);
        return map(result == KERN_SUCCESS ? KERN_FAILURE : result);
    }
    transferred = static_cast<uint32_t>(output);
    return Error::Ok;
}

Error DextTransport::bulkIn(uint8_t* data, uint32_t length, uint32_t timeoutMs, uint32_t& transferred) {
    if (!open_ || data == nullptr || length == 0) {
        return Error::Argument;
    }
    uint64_t input[2] = {length, timeoutMs};
    uint64_t output = 0;
    uint32_t outputCount = 1;
    size_t outputSize = length;
    kern_return_t result = IOConnectCallMethod(connection_, kBulkIn, input, 2, nullptr, 0, &output, &outputCount, data,
                                                &outputSize);
    if (result != KERN_SUCCESS || outputCount != 1) {
        if (std::getenv("DS620_DEBUG")) std::fprintf(stderr, "bulkIn kr=0x%x\n", result);
        return map(result == KERN_SUCCESS ? KERN_FAILURE : result);
    }
    transferred = static_cast<uint32_t>(outputSize);
    return Error::Ok;
}

Error DextTransport::abort() {
    if (!open_) {
        return Error::Argument;
    }
    return map(IOConnectCallMethod(connection_, kAbort, nullptr, 0, nullptr, 0, nullptr, nullptr, nullptr, nullptr));
}

}  // namespace ds620
