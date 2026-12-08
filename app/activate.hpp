#pragma once

#include <string>

namespace ds620 {

enum class Activation {
    Completed,
    NeedsReboot,
    Failed,
};

// Asks macOS to activate the embedded DS620Driver extension and waits until
// the request finishes. User approval leaves this call blocked.
Activation activateDriver(std::string& message);

// Asks macOS to deactivate the extension so another driver can claim the scanner.
Activation deactivateDriver(std::string& message);

}  // namespace ds620
