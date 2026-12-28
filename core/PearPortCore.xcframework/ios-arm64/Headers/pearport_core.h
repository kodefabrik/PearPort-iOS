// The part of PearPort that is written in Rust. See core/src.
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#pragma clang assume_nonnull begin

// Installs the developer image on this iPhone, over its own Wi-Fi and with a pairing
// record. The folder contains the files of PersonalizedImages/Xcode_iOS_DDI_Cryptex.
// Also needs the internet.
//
// Blocks for up to 100 seconds, so it must not be called on the main thread. The
// message is a readable result or problem, always with a closing zero.
bool pearport_install_image(const uint8_t *record, size_t length, const char *folder,
                            char *message, size_t capacity);

#pragma clang assume_nonnull end
