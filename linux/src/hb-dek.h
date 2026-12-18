#pragma once

#include <stdbool.h>
#include <stdint.h>

enum hb_keyring_result { HB_KEY_FOUND, HB_KEY_MISSING, HB_NO_SERVICE, HB_KEY_ERROR };
enum hb_dek_source { HB_DEK_FAILED, HB_DEK_FILE, HB_DEK_KEYRING };

enum hb_dek_source hb_dek_load(const char *dir, uint8_t dek[32],
                               enum hb_keyring_result (*lookup)(uint8_t *),
                               bool (*store)(const uint8_t *));
