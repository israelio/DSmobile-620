#include "activate.hpp"
#include "dext_transport.hpp"
#include "ds620/scanner.hpp"
#include "ds620/simulated_transport.hpp"

#include <algorithm>
#include <chrono>
#include <string>
#include <vector>

#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace {

std::string profilePath() {
    if (const char* path = std::getenv("DS620_PROFILE")) return path;
    const char* home = std::getenv("HOME");
    return std::string(home ? home : "") + "/Library/Application Support/DS620/white.bin";
}

bool loadProfile(ds620::WhiteProfile& profile) {
    FILE* f = std::fopen(profilePath().c_str(), "rb");
    if (f == nullptr) return false;
    profile.resize(ds620::kPageWidth * 3);
    const bool ok = std::fread(profile.data(), sizeof(float), profile.size(), f) == profile.size();
    std::fclose(f);
    if (!ok) profile.clear();
    return ok;
}

bool saveProfile(const ds620::WhiteProfile& profile) {
    const std::string path = profilePath();
    const size_t slash = path.rfind('/');
    if (slash != std::string::npos) std::system(("mkdir -p '" + path.substr(0, slash) + "'").c_str());
    FILE* f = std::fopen(path.c_str(), "wb");
    if (f == nullptr) return false;
    const bool ok = std::fwrite(profile.data(), sizeof(float), profile.size(), f) == profile.size();
    std::fclose(f);
    return ok;
}

const char* errorText(ds620::Error error) {
    switch (error) {
        case ds620::Error::Ok:
            return "ok";
        case ds620::Error::Transport:
            return "transport failed";
        case ds620::Error::Protocol:
            return "protocol error";
        case ds620::Error::Status:
            return "scanner reported a failed command";
        case ds620::Error::Short:
            return "short transfer";
        case ds620::Error::Argument:
            return "bad argument";
    }
    return "unknown error";
}

void usage() {
    std::fprintf(stderr,
                 "usage: ds620ctl inquiry [--mock]\n"
                 "\n"
                 "  helper          JSON-lines server for the DS620 Scan app (no activation)\n"
                 "  activate        install and activate DS620Driver (first-run setup)\n"
                 "  deactivate      remove DS620Driver so another driver can claim the scanner\n"
                 "  calibrate       scan a blank white sheet and save the white profile\n"
                 "  adf             read the document feeder status\n"
                 "  status          TEST UNIT READY and REQUEST SENSE\n"
                 "  inquiry         activate DS620Driver, then send SCSI INQUIRY\n"
                 "  --mock          answer from the in-process simulated scanner\n"
                 "  --no-activate   skip activation (a re-activation restarts the driver and detaches the scanner)\n");
}


// --- helper mode: JSON lines on stdin/stdout, used by the DS620 Scan app (see NativeEngine.swift) ---

std::string jsonString(const std::string& line, const char* key) {
    const std::string needle = std::string("\"") + key + "\"";
    size_t at = line.find(needle);
    if (at == std::string::npos) return "";
    at = line.find('"', line.find(':', at) + 1);
    if (at == std::string::npos) return "";
    std::string out;
    for (++at; at < line.size() && line[at] != '"'; ++at) {
        if (line[at] == '\\' && at + 1 < line.size()) ++at;
        out += line[at];
    }
    return out;
}

long jsonNumber(const std::string& line, const char* key, long fallback) {
    const std::string needle = std::string("\"") + key + "\"";
    size_t at = line.find(needle);
    if (at == std::string::npos) return fallback;
    at = line.find(':', at);
    return at == std::string::npos ? fallback : std::strtol(line.c_str() + at + 1, nullptr, 10);
}

std::string jsonEscape(const std::string& text) {
    std::string out;
    for (char c : text) {
        if (c == '"' || c == '\\') out += '\\';
        if (static_cast<unsigned char>(c) >= 0x20) out += c;
    }
    return out;
}

void replyError(long id, const char* code, const std::string& message) {
    std::printf("{\"id\":%ld,\"ok\":false,\"error\":{\"code\":\"%s\",\"message\":\"%s\"}}\n", id, code,
                jsonEscape(message).c_str());
    std::fflush(stdout);
}

// True when the feeder holds paper. `online` is false when the scanner does not answer.
bool feederLoaded(ds620::Scanner& scanner, bool& online) {
    bool loaded = false;
    online = scanner.feederLoaded(loaded) == ds620::Error::Ok;
    return online && loaded;
}

bool writePpm(const std::string& path, const std::vector<uint8_t>& rgb, uint32_t width, uint32_t height) {
    FILE* f = std::fopen(path.c_str(), "wb");
    if (f == nullptr) return false;
    std::fprintf(f, "P6\n%u %u\n255\n", width, height);
    const bool ok = std::fwrite(rgb.data(), 1, rgb.size(), f) == rgb.size();
    return std::fclose(f) == 0 && ok;
}

int helper() {
    ds620::DextTransport dext;
    char buffer[4096];
    while (std::fgets(buffer, sizeof(buffer), stdin) != nullptr) {
        const std::string line = buffer;
        const long id = jsonNumber(line, "id", 0);
        const std::string cmd = jsonString(line, "cmd");
        if (!dext.open()) {
            replyError(id, "deviceNotFound",
                       dext.openFailure() == ds620::DextTransport::OpenFailure::NotPermitted
                           ? "macOS refused the connection to the DS620 driver."
                           : "The DS620 driver does not own the scanner. Unplug it and plug it back in.");
            continue;
        }
        dext.abort();
        ds620::Scanner scanner(dext);
        if (cmd == "info") {
            ds620::Identity identity{};
            if (scanner.inquiry(identity) != ds620::Error::Ok) {
                replyError(id, "offline", "The scanner did not answer.");
                continue;
            }
            std::printf("{\"id\":%ld,\"ok\":true,\"model\":\"%s %s\",\"version\":\"%s\",\"protocol\":\"native\"}\n", id,
                        identity.vendor, identity.product, identity.revision);
        } else if (cmd == "status") {
            bool online = false;
            const bool loaded = feederLoaded(scanner, online);
            std::string detail;
            if (!online) detail = std::string("The scanner did not answer the ") + scanner.failedStep() + " request.";
            std::printf("{\"id\":%ld,\"ok\":true,\"online\":%s,\"feederLoaded\":%s,\"detail\":\"%s\"}\n", id,
                        online ? "true" : "false", loaded ? "true" : "false", jsonEscape(detail).c_str());
        } else if (cmd == "calibrate" || cmd == "scan") {
            const bool calibrating = cmd == "calibrate";
            const uint32_t dpi = calibrating ? 300 : static_cast<uint32_t>(jsonNumber(line, "dpi", 150));
            const std::string outDir = jsonString(line, "outDir");
            if (!calibrating && outDir.empty()) {
                replyError(id, "failed", "No output directory.");
                continue;
            }
            ds620::WhiteProfile profile;
            const bool haveProfile = !calibrating && loadProfile(profile);
            std::string files;
            bool failed = false;
            for (int page = 0; page < 100; ++page) {
                std::vector<uint8_t> image, rgb;
                uint32_t width = 0, lines = 0, outWidth = 0, outHeight = 0;
                // Live preview: a small unpack of what has arrived so far, at most every 200 ms.
                auto lastPreview = std::chrono::steady_clock::now();
                const ds620::Scanner::ChunkHandler onChunk =
                    [&](const std::vector<uint8_t>& partial, uint32_t partialWidth, uint32_t partialLines) {
                        const auto now = std::chrono::steady_clock::now();
                        if (now - lastPreview < std::chrono::milliseconds(200)) return;
                        lastPreview = now;
                        std::vector<uint8_t> small;
                        uint32_t smallWidth = 0, smallHeight = 0;
                        ds620::unpackPage(partial, partialWidth, partialLines / 3, std::min<uint32_t>(dpi, 75),
                                          haveProfile ? &profile : nullptr, small, smallWidth, smallHeight, dpi);
                        if (smallHeight == 0) return;
                        const std::string tmp = outDir + "/preview.tmp", path = outDir + "/preview.ppm";
                        if (!writePpm(tmp, small, smallWidth, smallHeight) || std::rename(tmp.c_str(), path.c_str()) != 0) return;
                        std::printf("{\"id\":%ld,\"event\":\"preview\",\"path\":\"%s\"}\n", id, jsonEscape(path).c_str());
                        std::fflush(stdout);
                    };
                const ds620::Error scanned =
                    scanner.scanPage(dpi, image, width, lines, calibrating ? ds620::Scanner::ChunkHandler() : onChunk);
                if (scanned == ds620::Error::Argument) {  // scanPage found the feeder empty
                    failed = page == 0;
                    if (failed) replyError(id, "noPaper", "No paper in the feeder.");
                    break;
                }
                if (scanned != ds620::Error::Ok) {
                    failed = true;
                    replyError(id, "failed", std::string("Scan failed: ") + errorText(scanned));
                    break;
                }
                ds620::unpackPage(image, width, lines / 3, dpi, haveProfile ? &profile : nullptr, rgb, outWidth,
                                  outHeight);
                if (calibrating) {
                    const bool ok = ds620::measureWhite(rgb, outWidth, outHeight, profile) && saveProfile(profile);
                    failed = !ok;
                    if (ok) std::printf("{\"id\":%ld,\"ok\":true}\n", id);
                    else replyError(id, "failed", "Calibration failed. Is a blank white sheet loaded?");
                    break;
                }
                const std::string path = outDir + "/page" + std::to_string(page + 1) + ".ppm";
                if (!writePpm(path, rgb, outWidth, outHeight)) {
                    failed = true;
                    replyError(id, "failed", "Could not write " + path);
                    break;
                }
                files += (files.empty() ? "\"" : ",\"") + jsonEscape(path) + "\"";
                break;  // the scanner feeds one sheet per scan
            }
            if (!failed && !calibrating) std::printf("{\"id\":%ld,\"ok\":true,\"files\":[%s]}\n", id, files.c_str());
        } else {
            replyError(id, "failed", "Unknown command " + cmd);
            continue;
        }
        std::fflush(stdout);
    }
    return 0;
}

int run(const char* command, bool mock, bool skipActivation) {
    ds620::SimulatedTransport simulated;
    ds620::DextTransport dext;
    ds620::Transport* transport = &simulated;
    if (!mock) {
        std::string activationMessage;
        ds620::Activation activation =
            skipActivation ? ds620::Activation::Completed : ds620::activateDriver(activationMessage);
        if (activation == ds620::Activation::Failed) {
            std::fprintf(stderr, "activation: %s\n",
                         activationMessage.empty() ? "failed" : activationMessage.c_str());
            return 1;
        }
        if (activation == ds620::Activation::NeedsReboot) {
            std::fprintf(stderr, "DS620Driver will become active after a reboot.\n");
            return 1;
        }
        if (!dext.open()) {
            if (dext.openFailure() == ds620::DextTransport::OpenFailure::NotPermitted) {
                std::fprintf(stderr,
                             "DS620Driver owns the scanner, but macOS refused the app's connection. "
                             "Check the app's userclient-access entitlement.\n");
            } else {
                std::fprintf(stderr,
                             "DS620Driver is allowed, but it does not own the scanner yet. "
                             "Unplug the scanner, plug it back in, and run inquiry again.\n");
            }
            return 1;
        }
        transport = &dext;
    }

    ds620::Scanner scanner(*transport);
    if (std::strcmp(command, "status") == 0) {
        if (std::getenv("DS620_RESERVE") != nullptr) {
            ds620::Error reserved = scanner.reserveUnit();
            std::printf("reserve: %s\n", reserved == ds620::Error::Ok ? "ok" : errorText(reserved));
        }
        if (const char* hex = std::getenv("DS620_CDB")) {
            uint8_t cdb[16] = {};
            unsigned length = 0;
            for (const char* p = hex; *p != '\0' && length < sizeof(cdb);) {
                char* end = nullptr;
                cdb[length++] = static_cast<uint8_t>(std::strtoul(p, &end, 16));
                p = end;
            }
            uint32_t got = 0;
            ds620::Error raw = scanner.command(false, cdb, static_cast<uint8_t>(length), nullptr, 0, 5000, got);
            std::printf("cdb: %s\n", raw == ds620::Error::Ok ? "ok" : errorText(raw));
        }
        ds620::Error ready = scanner.testUnitReady();
        std::printf("test unit ready: %s\n", ready == ds620::Error::Ok ? "ready" : errorText(ready));
        ds620::Sense sense{};
        ds620::Error error = scanner.requestSense(sense);
        if (error != ds620::Error::Ok) {
            std::fprintf(stderr, "request sense: %s\n", errorText(error));
            return 1;
        }
        std::printf("sense: key 0x%02x asc 0x%02x ascq 0x%02x\n", sense.key, sense.asc, sense.ascq);
        return 0;
    }
    if (std::strcmp(command, "raw") == 0) {
        // DS620_CDB="hex bytes" [DS620_LEN=n data-in bytes]
        transport->abort();
        const char* hex = std::getenv("DS620_CDB");
        if (hex == nullptr) {
            return 2;
        }
        uint8_t cdb[16] = {};
        unsigned length = 0;
        for (const char* p = hex; *p != '\0' && length < sizeof(cdb);) {
            char* end = nullptr;
            cdb[length++] = static_cast<uint8_t>(std::strtoul(p, &end, 16));
            p = end;
        }
        const char* lenText = std::getenv("DS620_LEN");
        uint32_t expect = lenText ? static_cast<uint32_t>(std::strtoul(lenText, nullptr, 0)) : 0;
        static uint8_t buffer[1 << 16];
        uint32_t got = 0;
        if (std::getenv("DS620_TUNNEL") != nullptr) {
            uint32_t count = 0;
            bool out = false;
            if (const char* hexOut = std::getenv("DS620_OUT")) {
                out = true;
                for (const char* p = hexOut; *p != '\0' && count < sizeof(buffer);) {
                    char* end = nullptr;
                    buffer[count++] = static_cast<uint8_t>(std::strtoul(p, &end, 16));
                    p = end;
                }
            }
            ds620::Error tunneled = scanner.tunnel(!out, cdb, static_cast<uint8_t>(length), buffer, out ? count : expect, 5000, got);
            std::printf("tunnel: %s, %u bytes:", errorText(tunneled), got);
            for (uint32_t i = 0; i < got && i < 128; ++i) {
                std::printf(" %02x", buffer[i]);
            }
            std::printf("\n");
            return tunneled == ds620::Error::Ok ? 0 : 1;
        }
        if (const char* out = std::getenv("DS620_OUT")) {
            // data-out payload as hex bytes
            uint32_t count = 0;
            for (const char* p = out; *p != '\0' && count < sizeof(buffer);) {
                char* end = nullptr;
                buffer[count++] = static_cast<uint8_t>(std::strtoul(p, &end, 16));
                p = end;
            }
            ds620::Error sent = scanner.command(false, cdb, static_cast<uint8_t>(length), buffer, count, 5000, got);
            std::printf("raw out: %s\n", errorText(sent));
            return sent == ds620::Error::Ok ? 0 : 1;
        }
        ds620::Error result = scanner.command(expect > 0, cdb, static_cast<uint8_t>(length), buffer, expect, 5000, got);
        std::printf("raw: %s, %u bytes:", errorText(result), got);
        for (uint32_t i = 0; i < got && i < 64; ++i) {
            std::printf(" %02x", buffer[i]);
        }
        std::printf("\n");
        if (result != ds620::Error::Ok) {
            ds620::Sense sense{};
            if (scanner.requestSense(sense) == ds620::Error::Ok) {
                std::printf("sense: key %x asc %02x ascq %02x\n", sense.key, sense.asc, sense.ascq);
            }
        }
        return result == ds620::Error::Ok ? 0 : 1;
    }
    if (std::strcmp(command, "scan") == 0 || std::strcmp(command, "calibrate") == 0) {
        const bool calibrating = std::strcmp(command, "calibrate") == 0;
        transport->abort();
        const char* dpiText = std::getenv("DS620_DPI");
        uint32_t dpi = calibrating ? 300 : dpiText ? static_cast<uint32_t>(std::strtoul(dpiText, nullptr, 0)) : 150;
        const char* path = std::getenv("DS620_OUTFILE");
        std::vector<uint8_t> image;
        uint32_t width = 0, lines = 0;
        ds620::Error scanned = scanner.scanPage(dpi, image, width, lines);
        std::vector<uint8_t> rgb;
        uint32_t outWidth = 0, outHeight = 0;
        if (scanned == ds620::Error::Ok) {
            ds620::WhiteProfile profile;
            const bool haveProfile = !calibrating && loadProfile(profile);
            ds620::unpackPage(image, width, lines / 3, dpi, haveProfile ? &profile : nullptr, rgb, outWidth, outHeight);
            if (calibrating) {
                const bool ok = ds620::measureWhite(rgb, outWidth, outHeight, profile) && saveProfile(profile);
                std::printf("calibrate: %s (%s)\n", ok ? "ok" : "failed, is a blank white sheet loaded?",
                            profilePath().c_str());
                return ok ? 0 : 1;
            }
        }
        std::printf("scan: %s, %u x %u rgb at %u dpi\n", errorText(scanned), outWidth, outHeight, dpi);
        if (path != nullptr && !rgb.empty()) {
            if (FILE* f = std::fopen(path, "wb")) {
                std::fprintf(f, "P6\n%u %u\n255\n", outWidth, outHeight);
                std::fwrite(rgb.data(), 1, rgb.size(), f);
                std::fclose(f);
            }
        }
        return scanned == ds620::Error::Ok ? 0 : 1;
    }
    if (std::strcmp(command, "adf") == 0) {
        // Brother's GetADFStatus: 2 bytes in; 01 00 seen with paper loaded.
        transport->abort();  // clear any stall left by an earlier failed command
        // Brother runs INQUIRY (5 and 165 bytes) and an NVM read before it touches the feeder.
        struct Step {
            const char* name;
            uint8_t cdb[10];
            uint32_t length;
        };
        const Step prelude[] = {
            {"inquiry 5", {0x12, 0, 0, 0, 0x05, 0, 0, 0, 0, 0}, 5},
            {"inquiry 165", {0x12, 0, 0, 0, 0xa5, 0, 0, 0, 0, 0}, 165},
            {"tur", {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}, 0},
            {"nvm read", {0x28, 0, 0x69, 0, 0x0a, 0x0d, 0, 0, 0x80, 0}, 128},
        };
        for (const Step& step : prelude) {
            if (std::getenv("DS620_SKIP") && step.cdb[0] == 0x12) {
                continue;
            }
            if (step.length == 0 && !std::getenv("DS620_TUR")) {
                continue;
            }
            uint8_t buffer[256] = {};
            uint32_t received = 0;
            ds620::Error result = scanner.command(step.length > 0, step.cdb, step.cdb[0] == 0 ? 6 : sizeof(step.cdb), buffer, step.length, 5000, received);
            std::printf("%s: %s, %u bytes\n", step.name, errorText(result), received);
            if (result != ds620::Error::Ok) {
                ds620::Sense sense{};
                if (scanner.requestSense(sense) == ds620::Error::Ok) {
                    std::printf("sense: key %x asc %02x ascq %02x\n", sense.key, sense.asc, sense.ascq);
                }
                return 1;
            }
        }
        const uint8_t cdb[10] = {0x08, 0, 0, 0, 0x02, 0, 0, 0, 0, 0};
        uint8_t data[2] = {};
        uint32_t got = 0;
        ds620::Error adf = scanner.command(true, cdb, sizeof(cdb), data, sizeof(data), 5000, got);
        std::printf("adf: %s, %u bytes: %02x %02x\n", errorText(adf), got, data[0], data[1]);
        return adf == ds620::Error::Ok ? 0 : 1;
    }
    ds620::Identity identity{};
    ds620::Error error = scanner.inquiry(identity);
    if (error != ds620::Error::Ok) {
        std::fprintf(stderr, "inquiry: %s\n", errorText(error));
        return 1;
    }
    std::printf("vendor: %s\nproduct: %s\nrevision: %s\ntype: %u\n", identity.vendor, identity.product,
                identity.revision, identity.peripheralType);
    return 0;
}

}  // namespace

int main(int argc, char** argv) {
    bool mock = false;
    bool skipActivation = false;
    const char* command = nullptr;
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--mock") == 0) {
            mock = true;
        } else if (std::strcmp(argv[i], "--no-activate") == 0) {
            skipActivation = true;
        } else if (command == nullptr) {
            command = argv[i];
        } else {
            usage();
            return 2;
        }
    }
    if (command != nullptr && std::strcmp(command, "helper") == 0) return helper();
    if (command != nullptr && std::strcmp(command, "activate") == 0) {
        std::string message;
        ds620::Activation result = ds620::activateDriver(message);
        if (result == ds620::Activation::Failed) {
            std::fprintf(stderr, "activation: %s\n", message.empty() ? "failed" : message.c_str());
            return 1;
        }
        std::printf(result == ds620::Activation::NeedsReboot ? "DS620Driver becomes active after a reboot.\n"
                                                             : "DS620Driver is active.\n");
        return 0;
    }
    if (command != nullptr && std::strcmp(command, "deactivate") == 0) {
        std::string message;
        ds620::Activation result = ds620::deactivateDriver(message);
        if (result == ds620::Activation::Failed) {
            std::fprintf(stderr, "deactivation: %s\n", message.empty() ? "failed" : message.c_str());
            return 1;
        }
        std::printf(result == ds620::Activation::NeedsReboot ? "DS620Driver goes away after a reboot.\n"
                                                             : "DS620Driver deactivated.\n");
        return 0;
    }
    if (command == nullptr || (std::strcmp(command, "inquiry") != 0 && std::strcmp(command, "status") != 0 && std::strcmp(command, "adf") != 0 && std::strcmp(command, "raw") != 0 && std::strcmp(command, "scan") != 0 && std::strcmp(command, "calibrate") != 0)) {
        usage();
        return command == nullptr ? 2 : 2;
    }
    return run(command, mock, skipActivation);
}
