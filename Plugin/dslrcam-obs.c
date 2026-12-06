// SPDX-License-Identifier: GPL-3.0-or-later
// OBS module shim: registers the "DSLRCam" async video source; all logic lives in DSLRCore.
#include <obs-module.h>
#include <obs-frontend-api.h>
#include "dslrcore.h"

OBS_DECLARE_MODULE()

struct dslrcam {
	obs_source_t *source;
	void *core;
	float color_matrix[16];
	float range_min[3];
	float range_max[3];
};

static const char *dslrcam_get_name(void *unused)
{
	UNUSED_PARAMETER(unused);
	return "DSLRCam";
}

/* Called from DSLRCore's queue; obs_source_output_video copies the planes. */
static void dslrcam_on_frame(void *ctx, const uint8_t *y, uint32_t y_stride, const uint8_t *uv, uint32_t uv_stride,
			     uint32_t width, uint32_t height, uint64_t timestamp_ns)
{
	struct dslrcam *s = ctx;
	struct obs_source_frame frame = {0};
	frame.data[0] = (uint8_t *)y;
	frame.data[1] = (uint8_t *)uv;
	frame.linesize[0] = y_stride;
	frame.linesize[1] = uv_stride;
	frame.width = width;
	frame.height = height;
	frame.format = VIDEO_FORMAT_NV12;
	frame.timestamp = timestamp_ns;
	frame.full_range = false;
	memcpy(frame.color_matrix, s->color_matrix, sizeof(frame.color_matrix));
	memcpy(frame.color_range_min, s->range_min, sizeof(frame.color_range_min));
	memcpy(frame.color_range_max, s->range_max, sizeof(frame.color_range_max));
	obs_source_output_video(s->source, &frame);
}

/* Live view follows OBS Virtual Camera (FR-06): macOS cannot tell us when an app stops watching. */
static void dslrcam_on_frontend_event(enum obs_frontend_event event, void *data)
{
	struct dslrcam *s = data;
	if (event == OBS_FRONTEND_EVENT_VIRTUALCAM_STARTED)
		dslrcore_set_live(s->core, true);
	else if (event == OBS_FRONTEND_EVENT_VIRTUALCAM_STOPPED)
		dslrcore_set_live(s->core, false);
}

/* OBS queues these onto its UI thread (QMetaObject::invokeMethod), so any thread may call. */
static void dslrcam_request_live(bool on)
{
	if (on)
		obs_frontend_start_virtualcam();
	else
		obs_frontend_stop_virtualcam();
}

static void *dslrcam_create(obs_data_t *settings, obs_source_t *source)
{
	UNUSED_PARAMETER(settings);
	struct dslrcam *s = bzalloc(sizeof(*s));
	s->source = source;
	/* We deliver 420v (video range) frames; JPEG's colour matrix is BT.601. */
	video_format_get_parameters_for_format(VIDEO_CS_601, VIDEO_RANGE_PARTIAL, VIDEO_FORMAT_NV12,
					       s->color_matrix, s->range_min, s->range_max);
	obs_source_set_async_unbuffered(source, true); /* newest frame wins: no queueing latency */
	s->core = dslrcore_create(dslrcam_on_frame, s, dslrcam_request_live);
	dslrcore_set_live(s->core, obs_frontend_virtualcam_active());
	obs_frontend_add_event_callback(dslrcam_on_frontend_event, s);
	return s;
}

static void dslrcam_destroy(void *data)
{
	struct dslrcam *s = data;
	obs_frontend_remove_event_callback(dslrcam_on_frontend_event, s);
	dslrcore_destroy(s->core); /* blocks until no more callbacks */
	bfree(s);
}

static struct obs_source_info dslrcam_source = {
	.id = "dslrcam_source",
	.type = OBS_SOURCE_TYPE_INPUT,
	.output_flags = OBS_SOURCE_ASYNC_VIDEO | OBS_SOURCE_DO_NOT_DUPLICATE,
	.get_name = dslrcam_get_name,
	.create = dslrcam_create,
	.destroy = dslrcam_destroy,
	.icon_type = OBS_ICON_TYPE_CAMERA,
};

bool obs_module_load(void)
{
	obs_register_source(&dslrcam_source);
	blog(LOG_INFO, "[dslrcam] loaded");
	return true;
}
