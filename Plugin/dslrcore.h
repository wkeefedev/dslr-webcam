// SPDX-License-Identifier: GPL-3.0-or-later
// C view of the Swift entry points in Core/Sources/DSLRCore/PluginAPI.swift.
#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef void (*dslr_frame_cb)(void *ctx, const uint8_t *y, uint32_t y_stride, const uint8_t *uv,
			      uint32_t uv_stride, uint32_t width, uint32_t height, uint64_t timestamp_ns);

/* Asks OBS to start/stop its Virtual Camera (the control channel's set-live); any thread. */
typedef void (*dslr_live_cb)(bool on);

void *dslrcore_create(dslr_frame_cb cb, void *ctx, dslr_live_cb request_live);
/* Live view on/off (follows OBS Virtual Camera). Placeholder frames while off. */
void dslrcore_set_live(void *handle, bool live);
/* Blocks until no further callbacks can happen. */
void dslrcore_destroy(void *handle);
