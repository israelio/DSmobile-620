#pragma once

#include "ds620/transport.hpp"

#include <functional>
#include <vector>

namespace ds620 {

struct ImagePoll {
    uint32_t status;  // 0 not ready, 1 data ready, 3 end of page
    uint32_t width;
    uint32_t lines;
    uint32_t address;
};

inline constexpr uint8_t kInquiryOpcode = 0x12;
inline constexpr uint32_t kInquiryLength = 36;
inline constexpr uint8_t kTestUnitReadyOpcode = 0x00;
inline constexpr uint8_t kReserveUnitOpcode = 0x16;
inline constexpr uint8_t kReleaseUnitOpcode = 0x17;
inline constexpr uint8_t kRequestSenseOpcode = 0x03;
inline constexpr uint32_t kSenseLength = 18;

struct Sense {
    uint8_t key;
    uint8_t asc;
    uint8_t ascq;
    uint8_t raw[kSenseLength];
};

struct Identity {
    char vendor[9];
    char product[17];
    char revision[5];
    uint8_t peripheralType;
};

// Speaks SCSI commands over bulk-only transport. No IOKit types.
class Scanner {
public:
    explicit Scanner(Transport& transport);

    Error inquiry(Identity& identity, uint32_t timeoutMs = kDefaultTimeoutMs);
    // Error::Status means the scanner is not ready; call requestSense for the reason.
    Error testUnitReady(uint32_t timeoutMs = kDefaultTimeoutMs);
    Error reserveUnit(uint32_t timeoutMs = kDefaultTimeoutMs);
    Error releaseUnit(uint32_t timeoutMs = kDefaultTimeoutMs);
    Error requestSense(Sense& sense, uint32_t timeoutMs = kDefaultTimeoutMs);

    // Raw CDB passthrough for protocol probing.
    Error command(bool dataIn, const uint8_t* cdb, uint8_t cdbLength, uint8_t* data, uint32_t dataLength,
                  uint32_t timeoutMs, uint32_t& transferred);

    // Brother tunnels scanner commands inside a vendor CDB (0xC5). `cdb` is the real scanner CDB;
    // data is the data-out payload or data-in buffer. On success `status` holds the 4-byte device status.
    Error tunnel(bool dataIn, const uint8_t* cdb, uint8_t cdbLength, uint8_t* data, uint32_t dataLength,
                 uint32_t timeoutMs, uint32_t& transferred);

    // Reads device memory (image data) with the vendor memory-read CDB.
    Error readMemory(uint32_t address, uint8_t* data, uint32_t length, uint32_t timeoutMs);
    Error pollImage(ImagePoll& poll, uint32_t timeoutMs);
    // Reads the document feeder sensor (Brother's GetADFStatus, with the commands it runs first).
    Error feederLoaded(bool& loaded);
    // Name of the command feederLoaded was running when it failed (for troubleshooting messages).
    const char* failedStep() const { return failedStep_; }
    // Runs the whole scan sequence for one page. `image` receives the scanner's native rows: each row is
    // three colour planes (R, then G, then B) of `width` bytes; `lines` counts plane lines (3 per row). Use unpackPage to turn it into RGB.
    // `onChunk`, when given, runs after each chunk arrives with everything read so far (same layout as `image`).
    using ChunkHandler = std::function<void(const std::vector<uint8_t>& image, uint32_t width, uint32_t lines)>;
    Error scanPage(uint32_t dpi, std::vector<uint8_t>& image, uint32_t& width, uint32_t& lines,
                   const ChunkHandler& onChunk = nullptr);

private:
    Error vendorSet(uint8_t index, const uint8_t* data, uint32_t length, uint32_t timeoutMs);
    Error vendorGet(uint8_t index, uint8_t* data, uint32_t length, uint32_t timeoutMs);
    Error commandOnce(bool dataIn, const uint8_t* cdb, uint8_t cdbLength, uint8_t* data, uint32_t dataLength,
                      uint32_t timeoutMs, uint32_t& transferred);
    Transport& transport_;
    uint32_t nextTag_;
    const char* failedStep_ = "";
};

// Per-column white gain (kPageWidth * 3 floats, packed RGB order) that flattens the sensor's uneven response.
using WhiteProfile = std::vector<float>;
inline constexpr uint32_t kPageWidth = 2480;

// Turns the native planar rows from scanPage (300 dpi across; 300 down, or 600 down when scanned above 300 dpi)
// into packed RGB at `dpi` (use the same dpi as scanPage). Drops the calibration
// rows at the top and the unused sensor margin at the sides, applies `white` if given (it may be null), then
// resamples (area average down, bilinear up) to `dpi`. The result is A4-wide (2480 px at 300 dpi); Dark rows after the paper's end are
// trimmed. `rawLines` counts rows, not plane lines. `scanDpi` is the dpi the page was scanned at when it differs
// from `dpi` (live previews of a partial page); 0 means the same.
void unpackPage(const std::vector<uint8_t>& raw, uint32_t rawWidth, uint32_t rawLines, uint32_t dpi,
                const WhiteProfile* white, std::vector<uint8_t>& rgb, uint32_t& width, uint32_t& height,
                uint32_t scanDpi = 0);

// Builds a white profile from a 300 dpi unpackPage result of a blank white sheet.
bool measureWhite(const std::vector<uint8_t>& rgb300, uint32_t width, uint32_t height, WhiteProfile& profile);

}  // namespace ds620
