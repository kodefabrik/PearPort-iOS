// The part of PearPort that talks to iOS, written in Rust. See core/src.
//
// Every function blocks until it is done, so none may be called on the main thread.
// The message is a readable result or problem, always with a closing zero.
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#pragma clang assume_nonnull begin

typedef struct PearPortLink PearPortLink;

// Connects to this iPhone with a pairing record. Takes 10 seconds at most.
// Returns NULL if it failed.
PearPortLink *_Nullable pearport_connect(const uint8_t *record, size_t length,
                                         char *message, size_t capacity);

// Installs the developer image from a folder with the files of
// PersonalizedImages/Xcode_iOS_DDI_Cryptex. Needs the internet, 90 seconds at most.
bool pearport_prepare_image(const PearPortLink *link, const char *folder,
                            char *message, size_t capacity);

// Sets the location that this iPhone reports. After a failed call to set or clear,
// the connection can't be used any more and only pearport_disconnect is left.
bool pearport_set(const PearPortLink *link, double latitude, double longitude,
                  char *message, size_t capacity);

// Returns to the real location.
bool pearport_clear(const PearPortLink *link, char *message, size_t capacity);

// Ends the connection and frees it.
void pearport_disconnect(PearPortLink *_Nullable link);

#pragma clang assume_nonnull end
