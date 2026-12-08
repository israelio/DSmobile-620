#include <algorithm>
#include <chrono>
#include "ds620/scanner.hpp"

#include <cstdio>
#include <cstdlib>
#include <cstring>

#include <unistd.h>

namespace ds620 {
namespace {

constexpr uint32_t kCbwSignature = 0x43425355;  // 'USBC'
constexpr uint32_t kCswSignature = 0x53425355;  // 'USBS'
constexpr uint8_t kCbwFlagIn = 0x80;
constexpr uint8_t kCswStatusOk = 0x00;
constexpr size_t kCbwSize = 31;
constexpr size_t kCswSize = 13;
constexpr size_t kCdbSize = 16;

struct CommandBlock {
    uint32_t signature;
    uint32_t tag;
    uint32_t dataTransferLength;
    uint8_t flags;
    uint8_t lun;
    uint8_t cbLength;
    uint8_t cb[kCdbSize];
} __attribute__((packed));

struct CommandStatus {
    uint32_t signature;
    uint32_t tag;
    uint32_t dataResidue;
    uint8_t status;
} __attribute__((packed));

static_assert(sizeof(CommandBlock) == kCbwSize, "CBW is 31 bytes");
static_assert(sizeof(CommandStatus) == kCswSize, "CSW is 13 bytes");

void copyField(char* dest, size_t destSize, const uint8_t* src, size_t srcSize) {
    size_t end = srcSize;
    while (end > 0 && (src[end - 1] == ' ' || src[end - 1] == '\0')) {
        end -= 1;
    }
    if (end >= destSize) {
        end = destSize - 1;
    }
    std::memcpy(dest, src, end);
    dest[end] = '\0';
}

}  // namespace

Scanner::Scanner(Transport& transport) : transport_(transport), nextTag_(1) {}

Error Scanner::command(bool dataIn, const uint8_t* cdb, uint8_t cdbLength, uint8_t* data, uint32_t dataLength,
                       uint32_t timeoutMs, uint32_t& transferred) {
    Error error = commandOnce(dataIn, cdb, cdbLength, data, dataLength, timeoutMs, transferred);
    if (error == Error::Transport || error == Error::Protocol) {
        transport_.abort();
    }
    return error;
}

Error Scanner::commandOnce(bool dataIn, const uint8_t* cdb, uint8_t cdbLength, uint8_t* data, uint32_t dataLength,
                           uint32_t timeoutMs, uint32_t& transferred) {
    if (cdb == nullptr || cdbLength == 0 || cdbLength > kCdbSize) {
        return Error::Argument;
    }
    if (dataLength > 0 && data == nullptr) {
        return Error::Argument;
    }

    CommandBlock block{};
    block.signature = kCbwSignature;
    block.tag = nextTag_++;
    block.dataTransferLength = dataLength;
    block.flags = dataIn ? kCbwFlagIn : 0;
    block.lun = 0;
    block.cbLength = cdbLength;
    std::memcpy(block.cb, cdb, cdbLength);

    uint32_t sent = 0;
    Error error = transport_.bulkOut(reinterpret_cast<const uint8_t*>(&block), kCbwSize, timeoutMs, sent);
    if (error != Error::Ok) {
        if (std::getenv("DS620_DEBUG")) std::fprintf(stderr, "stage cbw failed: %d\n", static_cast<int>(error));
        return error;
    }
    if (sent != kCbwSize) {
        return Error::Short;
    }

    transferred = 0;
    if (dataLength > 0) {
        if (dataIn) {
            error = transport_.bulkIn(data, dataLength, timeoutMs, transferred);
        } else {
            error = transport_.bulkOut(data, dataLength, timeoutMs, transferred);
        }
        if (error != Error::Ok) {
            if (std::getenv("DS620_DEBUG")) std::fprintf(stderr, "stage data failed: %d\n", static_cast<int>(error));
            if (dataIn && error == Error::Transport) {
                // Device stalled the data phase: clear the halt and collect the CSW so the command ends cleanly.
                transport_.abort();
                CommandStatus stalled{};
                uint32_t stalledBytes = 0;
                if (transport_.bulkIn(reinterpret_cast<uint8_t*>(&stalled), kCswSize, timeoutMs, stalledBytes) == Error::Ok &&
                    stalledBytes == kCswSize && stalled.signature == kCswSignature && stalled.tag == block.tag) {
                    return stalled.status != kCswStatusOk ? Error::Status : Error::Transport;
                }
            }
            return error;
        }
    }

    CommandStatus status{};
    uint32_t statusBytes = 0;
    error = transport_.bulkIn(reinterpret_cast<uint8_t*>(&status), kCswSize, timeoutMs, statusBytes);
    if (error != Error::Ok) {
        if (std::getenv("DS620_DEBUG")) std::fprintf(stderr, "stage csw failed: %d (data got %u)\n", static_cast<int>(error), transferred);
        return error;
    }
    // Some units/ports return an otherwise valid CSW with a blanked signature; accept it when the tag matches.
    const bool blankSignature = status.signature == 0 && status.tag == block.tag && statusBytes == kCswSize;
    if (statusBytes != kCswSize || (status.signature != kCswSignature && !blankSignature) || status.tag != block.tag) {
        if (std::getenv("DS620_DEBUG")) {
            std::fprintf(stderr, "bad CSW: got %u bytes, signature %08x (want %08x), tag %u (want %u), status %u, data got %u\n",
                         statusBytes, status.signature, kCswSignature, status.tag, block.tag, status.status, transferred);
            const uint8_t* raw = reinterpret_cast<const uint8_t*>(&status);
            std::fprintf(stderr, "bad CSW raw:");
            for (size_t i = 0; i < sizeof(status); ++i) std::fprintf(stderr, " %02x", raw[i]);
            std::fprintf(stderr, "\ncdb:");
            for (uint8_t i = 0; i < cdbLength; ++i) std::fprintf(stderr, " %02x", cdb[i]);
            std::fprintf(stderr, " (%s, %u data bytes)\n", dataIn ? "in" : "out", dataLength);
        }
        return Error::Protocol;
    }
    if (status.status != kCswStatusOk) {
        return Error::Status;
    }
    return Error::Ok;
}

namespace {

void vendorCdb(uint8_t* cdb, uint32_t length, uint8_t operation, uint8_t index) {
    std::memset(cdb, 0, 16);
    cdb[0] = 0xc5;
    cdb[1] = 0x07;
    cdb[6] = static_cast<uint8_t>(length >> 24);
    cdb[7] = static_cast<uint8_t>(length >> 16);
    cdb[8] = static_cast<uint8_t>(length >> 8);
    cdb[9] = static_cast<uint8_t>(length);
    cdb[10] = 0x02;
    cdb[11] = operation;
    cdb[12] = index;
}

}  // namespace

// Operation 3 sends data to the device.
Error Scanner::vendorSet(uint8_t index, const uint8_t* data, uint32_t length, uint32_t timeoutMs) {
    uint8_t cdb[16];
    vendorCdb(cdb, length, 0x03, index);
    uint32_t done = 0;
    return command(false, cdb, sizeof(cdb), const_cast<uint8_t*>(data), length, timeoutMs, done);
}

// Operation 1 starts a read and returns a stale buffer; operation 2 returns the real data.
Error Scanner::vendorGet(uint8_t index, uint8_t* data, uint32_t length, uint32_t timeoutMs) {
    uint8_t cdb[16];
    uint32_t done = 0;
    vendorCdb(cdb, length, 0x01, index);
    command(true, cdb, sizeof(cdb), data, length, timeoutMs, done);
    vendorCdb(cdb, length, 0x02, index);
    return command(true, cdb, sizeof(cdb), data, length, timeoutMs, done);
}

Error Scanner::tunnel(bool dataIn, const uint8_t* cdb, uint8_t cdbLength, uint8_t* data, uint32_t dataLength,
                      uint32_t timeoutMs, uint32_t& transferred) {
    transferred = 0;
    Error error = Error::Ok;
    if (dataLength > 0 && !dataIn) {
        // Data-out travels in the same SetData as the CDB: 10-byte CDB followed by the payload.
        if (cdbLength + dataLength > 0x10000) {
            return Error::Argument;
        }
        uint8_t packet[0x10000];
        std::memcpy(packet, cdb, cdbLength);
        std::memcpy(packet + cdbLength, data, dataLength);
        error = vendorSet(0, packet, cdbLength + dataLength, timeoutMs);
        transferred = dataLength;
    } else {
        error = vendorSet(0, cdb, cdbLength, timeoutMs);
        if (error == Error::Ok && dataLength > 0) {
            error = vendorGet(0, data, dataLength, timeoutMs);
            transferred = dataLength;
        }
    }
    if (error != Error::Ok) {
        if (std::getenv("DS620_DEBUG")) std::fprintf(stderr, "tunnel: command/data phase failed, error %d\n", static_cast<int>(error));
        return error;
    }
    uint8_t status[4] = {};
    error = vendorGet(1, status, sizeof(status), timeoutMs);
    if (error != Error::Ok) {
        if (std::getenv("DS620_DEBUG")) std::fprintf(stderr, "tunnel: status read failed, error %d\n", static_cast<int>(error));
        return error;
    }
    if (std::getenv("DS620_DEBUG")) std::fprintf(stderr, "status %02x %02x %02x %02x\n", status[0], status[1], status[2], status[3]);
    // INQUIRY answers 00 00 02 02 with valid data; only the first two bytes flag failure.
    return (status[0] | status[1]) == 0 ? Error::Ok : Error::Status;
}

// Image data is read straight from device memory with a plain (untunnelled) vendor CDB.
Error Scanner::readMemory(uint32_t address, uint8_t* data, uint32_t length, uint32_t timeoutMs) {
    while (length > 0) {
        const uint32_t limit = 0x10000;
        uint32_t chunk = length < limit ? length : limit;
        uint8_t cdb[16] = {};
        cdb[0] = 0xc3;
        cdb[1] = 0x07;
        for (int i = 0; i < 4; ++i) {
            cdb[2 + i] = static_cast<uint8_t>(address >> (24 - 8 * i));
            cdb[6 + i] = static_cast<uint8_t>(chunk >> (24 - 8 * i));
        }
        uint32_t done = 0;
        Error error = command(true, cdb, sizeof(cdb), data, chunk, timeoutMs, done);
        if (error != Error::Ok) {
            return error;
        }
        address += chunk;
        data += chunk;
        length -= chunk;
    }
    return Error::Ok;
}

Error Scanner::pollImage(ImagePoll& poll, uint32_t timeoutMs) {
    uint8_t raw[24] = {};
    Error error = vendorGet(2, raw, sizeof(raw), timeoutMs);
    if (error != Error::Ok) {
        return error;
    }
    auto word = [&](int offset) {
        return static_cast<uint32_t>(raw[offset]) | static_cast<uint32_t>(raw[offset + 1]) << 8 |
               static_cast<uint32_t>(raw[offset + 2]) << 16 | static_cast<uint32_t>(raw[offset + 3]) << 24;
    };
    if (std::getenv("DS620_DEBUG") && word(0) != 0) {
        for (int i = 0; i < 24; ++i) std::fprintf(stderr, "%02x ", raw[i]);
        std::fprintf(stderr, "\n");
    }
    poll.status = word(0);
    poll.width = word(12);
    poll.lines = word(16);
    poll.address = word(20);
    return Error::Ok;
}

Error Scanner::feederLoaded(bool& loaded) {
    loaded = false;
    uint32_t got = 0;
    uint8_t buffer[0x100] = {};
    const uint8_t inquiry5[] = {0x12, 0, 0, 0, 5, 0};
    const uint8_t inquiry165[] = {0x12, 0, 0, 0, 0xa5, 0};
    const uint8_t nvm[] = {0x28, 0, 0x69, 0, 0x0a, 0x0d, 0, 0, 0x80, 0};
    const uint8_t adf[] = {0x08, 0, 0, 0, 2, 0, 0, 0, 0, 0};
    Error e;
    failedStep_ = "INQUIRY (5 bytes)";
    if ((e = tunnel(true, inquiry5, sizeof(inquiry5), buffer, 5, 10000, got)) != Error::Ok) return e;
    failedStep_ = "INQUIRY (165 bytes)";
    if ((e = tunnel(true, inquiry165, sizeof(inquiry165), buffer, 165, 10000, got)) != Error::Ok) return e;
    failedStep_ = "NVM read";
    if ((e = tunnel(true, nvm, sizeof(nvm), buffer, 128, 10000, got)) != Error::Ok) return e;
    failedStep_ = "feeder sensor read";
    if ((e = tunnel(true, adf, sizeof(adf), buffer, 2, 10000, got)) != Error::Ok) return e;
    loaded = buffer[0] == 1;
    return Error::Ok;
}

Error Scanner::scanPage(uint32_t dpi, std::vector<uint8_t>& image, uint32_t& width, uint32_t& lines,
                        const ChunkHandler& onChunk) {
    const bool debug = std::getenv("DS620_DEBUG") != nullptr;
    image.clear();
    width = lines = 0;
    uint32_t got = 0;
    uint8_t buffer[0x100] = {};
    auto step = [&](const char* name, bool in, std::initializer_list<uint8_t> cdb, std::initializer_list<uint8_t> payload,
                    uint32_t inLength) {
        std::vector<uint8_t> c(cdb);
        std::vector<uint8_t> out(payload);
        Error e = tunnel(in, c.data(), static_cast<uint8_t>(c.size()), out.empty() ? buffer : out.data(),
                         out.empty() ? inLength : static_cast<uint32_t>(out.size()), 10000, got);
        if (debug) std::fprintf(stderr, "%s: %d\n", name, static_cast<int>(e));
        return e;
    };
    Error e;
    if ((e = step("inquiry5", true, {0x12, 0, 0, 0, 5, 0}, {}, 5)) != Error::Ok) return e;
    if ((e = step("inquiry165", true, {0x12, 0, 0, 0, 0xa5, 0}, {}, 165)) != Error::Ok) return e;
    if ((e = step("nvm", true, {0x28, 0, 0x69, 0, 0x0a, 0x0d, 0, 0, 0x80, 0}, {}, 128)) != Error::Ok) return e;
    if ((e = step("adf", true, {0x08, 0, 0, 0, 2, 0, 0, 0, 0, 0}, {}, 2)) != Error::Ok) return e;
    if (buffer[0] != 1) return Error::Argument;  // no paper
    if ((e = step("param", true, {0x28, 0, 0xa0, 0, 0x0a, 0x0d, 0, 0, 2, 0}, {}, 2)) != Error::Ok) return e;
    if ((e = step("send95", false, {0x2a, 0, 0x95, 0, 0, 1, 0, 0, 2, 0}, {0, 0x78}, 0)) != Error::Ok) return e;
    if ((e = step("send96", false, {0x2a, 0, 0x96, 0, 0, 1, 0, 0, 2, 0}, {0, 0x78}, 0)) != Error::Ok) return e;
    if ((e = step("send83", false, {0x2a, 0, 0x83, 0, 0, 0, 0, 0, 0x12, 0},
                  {4, 0, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0, 0, 0, 0, 0, 4, 0}, 0)) != Error::Ok) return e;
    // Brother's driver scans 600 dpi as 300 across x 600 down; the rest is software (log: IO XRes 300 / YRes 600).
    const bool tall = dpi > 300;
    const uint8_t xRes0 = 0x01, xRes1 = 0x2c;
    const uint8_t yRes0 = tall ? 0x02 : 0x01, yRes1 = tall ? 0x58 : 0x2c;
    const uint8_t len0 = tall ? 0x21 : 0x10, len1 = tall ? 0xc0 : 0xe0;
    if ((e = step("window", false, {0x24, 0, 0, 0, 0, 0, 0, 0, 0x4f, 0},
                  {0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x47, 0x00, 0x00, xRes0, xRes1, yRes0, yRes1, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x28, 0x80, 0x00, 0x00, 0x43, 0x80, 0x80, 0x80, 0x80, 0x05, 0x08, 0x00, 0x00, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xff, 0x1d, 0xe0, 0xff, 0x00, 0x1e, 0x60, len0, len1, 0x10, 0x00, 0x00, 0x64, 0x00, 0x64, 0x00, 0x64, 0x80, 0x00, 0x00, 0x00, 0x0b, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00},
                  0)) != Error::Ok) return e;
    if ((e = step("reserve", false, {0x16, 0, 0, 0, 0, 0, 0, 0, 0, 0}, {}, 0)) != Error::Ok) return e;
    if ((e = step("scan", false, {0x1b, 0, 0, 0, 0, 0x80, 0, 0, 0, 0}, {}, 0)) != Error::Ok) return e;

    const uint8_t readCdb[10] = {0x28, 0, 0, 0, 0x0a, 0x0d, 0x1f, 0xea, 0xe0, 0};
    for (int idle = 0;;) {
        uint8_t status[4];
        if ((e = vendorSet(0, readCdb, sizeof(readCdb), 10000)) != Error::Ok) break;
        ImagePoll poll{};
        for (;;) {
            if ((e = pollImage(poll, 10000)) != Error::Ok) break;
            if (poll.status != 0) break;
            if (++idle > 20000) { e = Error::Short; break; }
            usleep(4000);
        }
        if (e != Error::Ok) break;
        if (debug) std::fprintf(stderr, "poll status %u width %u lines %u addr %08x\n", poll.status, poll.width, poll.lines, poll.address);
        if (poll.status == 3) break;
        if (poll.status != 1) { e = Error::Protocol; break; }
        idle = 0;
        size_t offset = image.size();
        uint32_t size = poll.width * poll.lines;
        image.resize(offset + size);
        if ((e = readMemory(poll.address, image.data() + offset, size, 10000)) != Error::Ok) break;
        if (debug) {
            static auto t0 = std::chrono::steady_clock::now();
            auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - t0).count();
            std::fprintf(stderr, "chunk at %lld ms\n", static_cast<long long>(ms));
        }
        width = poll.width;
        lines += poll.lines;
        if (onChunk) onChunk(image, width, lines);
        vendorGet(1, status, sizeof(status), 10000);
    }
    const uint8_t release[10] = {0x17, 0, 0, 0, 0, 0, 0, 0, 0, 0};
    tunnel(false, release, sizeof(release), nullptr, 0, 10000, got);
    // Brother ends every job by setting the power-save time; without it the next scan reads stale memory.
    uint8_t powerSave[2] = {0x00, 0x0f};
    const uint8_t powerSaveCdb[10] = {0x2a, 0, 0xa2, 0, 0, 0, 0, 0, 2, 0};
    tunnel(false, powerSaveCdb, sizeof(powerSaveCdb), powerSave, sizeof(powerSave), 10000, got);
    return e;
}

namespace {
struct Tap {
    uint32_t index;
    float weight;
};

// Source taps for each of `outCount` samples when resampling `srcCount` at srcDpi to dstDpi: area average when
// shrinking, linear interpolation when enlarging.
std::vector<std::vector<Tap>> makeTaps(uint32_t srcCount, uint32_t srcDpi, uint32_t outCount, uint32_t dstDpi) {
    std::vector<std::vector<Tap>> taps(outCount);
    const double step = static_cast<double>(srcDpi) / dstDpi;
    for (uint32_t o = 0; o < outCount; ++o) {
        if (dstDpi > srcDpi) {
            const double pos = std::max(0.0, std::min<double>(srcCount - 1, (o + 0.5) * step - 0.5));
            const uint32_t i0 = static_cast<uint32_t>(pos), i1 = std::min(i0 + 1, srcCount - 1);
            const float f = static_cast<float>(pos - i0);
            taps[o] = {{i0, 1 - f}, {i1, f}};
        } else {
            const double lo = o * step, hi = std::min<double>(srcCount, (o + 1) * step);
            for (uint32_t i = static_cast<uint32_t>(lo); i < srcCount && i < hi; ++i) {
                const double w = std::min<double>(i + 1, hi) - std::max<double>(i, lo);
                if (w > 0) taps[o].push_back({i, static_cast<float>(w / (hi - lo))});
            }
        }
    }
    return taps;
}
}  // namespace

void unpackPage(const std::vector<uint8_t>& raw, uint32_t rawWidth, uint32_t rawLines, uint32_t dpi,
                const WhiteProfile* white, std::vector<uint8_t>& rgb, uint32_t& width, uint32_t& height,
                uint32_t scanDpi) {
    // Measured on the test page at 300 dpi: the paper spans sensor columns 8..2487 and starts at row 68.
    // Above 300 dpi the scanner steps 600 dpi down the page but stays at 300 dpi across, so rows double.
    constexpr uint32_t kLeft = 8, kWidth = kPageWidth, kTop = 68, kNativeDpi = 300;
    rgb.clear();
    width = height = 0;
    const uint32_t rowDpi = (scanDpi != 0 ? scanDpi : dpi) > kNativeDpi ? 600 : kNativeDpi;
    const uint32_t rowScale = rowDpi / kNativeDpi;
    const size_t rowBytes = static_cast<size_t>(rawWidth) * 3;
    if (dpi == 0 || dpi > 600 || rawWidth < kLeft + kWidth || rawLines <= kTop * rowScale ||
        raw.size() < rowBytes * rawLines || (white != nullptr && white->size() != kWidth * 3)) {
        return;
    }
    // The scanner keeps reading dark rows after the paper ends; drop them. A paper row's mean (green plane,
    // sampled) is far above the dark rows' (~10-30). Narrow paper such as an ID card covers only part of the
    // width, so a row counts as paper when enough samples are bright, not when the whole row averages bright.
    // Measured at 400 dpi: the 600-row mode starts about 10 rows later than 2x the 300-row offset.
    const uint32_t top = rowScale > 1 ? kTop * rowScale + 10 : kTop;
    uint32_t paperEnd = rawLines;
    while (paperEnd > top + 1) {
        const uint8_t* plane = raw.data() + (paperEnd - 1) * rowBytes + rawWidth + kLeft;
        uint32_t bright = 0, count = 0;
        for (uint32_t x = 0; x < kWidth; x += 8, ++count) bright += plane[x] >= 100;
        if (bright * 20 >= count) break;  // at least 5% of the row
        --paperEnd;
    }
    const uint32_t srcHeight = paperEnd - top;
    width = kWidth * dpi / kNativeDpi;
    height = static_cast<uint32_t>(static_cast<uint64_t>(srcHeight) * dpi / rowDpi);
    const auto xTaps = makeTaps(kWidth, kNativeDpi, width, dpi);
    const auto yTaps = makeTaps(srcHeight, rowDpi, height, dpi);
    rgb.resize(static_cast<size_t>(width) * height * 3);
    for (uint32_t y = 0; y < height; ++y) {
        for (uint32_t x = 0; x < width; ++x) {
            for (uint32_t c = 0; c < 3; ++c) {
                float sum = 0;
                for (const Tap& ty : yTaps[y]) {
                    const uint8_t* plane = raw.data() + (top + ty.index) * rowBytes + c * rawWidth + kLeft;
                    float row = 0;
                    for (const Tap& tx : xTaps[x]) {
                        row += tx.weight * (white ? std::min(255.0f, plane[tx.index] * (*white)[tx.index * 3 + c])
                                                  : plane[tx.index]);
                    }
                    sum += ty.weight * row;
                }
                rgb[(static_cast<size_t>(y) * width + x) * 3 + c] = static_cast<uint8_t>(std::min(255.0f, sum + 0.5f));
            }
        }
    }
}

bool measureWhite(const std::vector<uint8_t>& rgb300, uint32_t width, uint32_t height, WhiteProfile& profile) {
    constexpr uint32_t kFirstRow = 150, kLastMargin = 400;
    constexpr float kTarget = 250.0f;
    profile.clear();
    if (width != kPageWidth || height < kFirstRow + kLastMargin + 100 || rgb300.size() < size_t(width) * height * 3) {
        return false;
    }
    const uint32_t rows = height - kLastMargin - kFirstRow;
    profile.assign(size_t(width) * 3, 1.0f);
    std::vector<bool> dark(width, false);
    uint32_t darkColumns = 0;
    for (uint32_t x = 0; x < width; ++x) {
        for (uint32_t c = 0; c < 3; ++c) {
            double sum = 0;
            for (uint32_t y = kFirstRow; y < kFirstRow + rows; ++y) sum += rgb300[(size_t(y) * width + x) * 3 + c];
            const double mean = sum / rows;
            if (mean < 60) {  // sheet-edge shadow or dirt, not paper
                dark[x] = true;
                continue;
            }
            profile[size_t(x) * 3 + c] = static_cast<float>(kTarget / mean);
        }
        darkColumns += dark[x];
    }
    if (darkColumns > width / 50) return false;  // not a white sheet
    // Dark columns borrow the nearest good column's gain.
    for (uint32_t x = 0; x < width; ++x) {
        if (!dark[x]) continue;
        uint32_t n = x;
        while (n < width && dark[n]) ++n;
        if (n == width) {
            n = x;
            while (n > 0 && dark[n]) --n;
        }
        for (uint32_t c = 0; c < 3; ++c) profile[size_t(x) * 3 + c] = profile[size_t(n) * 3 + c];
    }
    return true;
}

Error Scanner::inquiry(Identity& identity, uint32_t timeoutMs) {
    uint8_t cdb[6] = {kInquiryOpcode, 0, 0, 0, static_cast<uint8_t>(kInquiryLength), 0};
    uint8_t raw[kInquiryLength] = {};
    uint32_t got = 0;
    Error error = command(true, cdb, sizeof(cdb), raw, kInquiryLength, timeoutMs, got);
    if (error != Error::Ok) {
        return error;
    }
    if (got < kInquiryLength) {
        return Error::Short;
    }

    identity = {};
    identity.peripheralType = raw[0] & 0x1f;
    copyField(identity.vendor, sizeof(identity.vendor), raw + 8, 8);
    copyField(identity.product, sizeof(identity.product), raw + 16, 16);
    copyField(identity.revision, sizeof(identity.revision), raw + 32, 4);
    return Error::Ok;
}

Error Scanner::testUnitReady(uint32_t timeoutMs) {
    uint8_t cdb[6] = {kTestUnitReadyOpcode, 0, 0, 0, 0, 0};
    uint32_t got = 0;
    return command(true, cdb, sizeof(cdb), nullptr, 0, timeoutMs, got);
}

Error Scanner::reserveUnit(uint32_t timeoutMs) {
    uint8_t cdb[6] = {kReserveUnitOpcode, 0, 0, 0, 0, 0};
    uint32_t got = 0;
    return command(true, cdb, sizeof(cdb), nullptr, 0, timeoutMs, got);
}

Error Scanner::releaseUnit(uint32_t timeoutMs) {
    uint8_t cdb[6] = {kReleaseUnitOpcode, 0, 0, 0, 0, 0};
    uint32_t got = 0;
    return command(true, cdb, sizeof(cdb), nullptr, 0, timeoutMs, got);
}

Error Scanner::requestSense(Sense& sense, uint32_t timeoutMs) {
    uint8_t cdb[6] = {kRequestSenseOpcode, 0, 0, 0, static_cast<uint8_t>(kSenseLength), 0};
    sense = {};
    uint32_t got = 0;
    Error error = command(true, cdb, sizeof(cdb), sense.raw, kSenseLength, timeoutMs, got);
    if (error != Error::Ok) {
        return error;
    }
    if (got < 14) {
        return Error::Short;
    }
    sense.key = sense.raw[2] & 0x0f;
    sense.asc = sense.raw[12];
    sense.ascq = sense.raw[13];
    return Error::Ok;
}

}  // namespace ds620
