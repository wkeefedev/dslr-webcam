// SPDX-License-Identifier: GPL-3.0-or-later
// Live view probe: loop gp_camera_capture_preview, emit CSV (t_ms,bytes,width,height,fnv).
// Usage: lvprobe <seconds> [configkey=value ...]   |   lvprobe --selftest
// Build: cc -O2 -o tools/lvprobe tools/lvprobe.c $(pkg-config --cflags --libs libgphoto2)
#include <assert.h>
#include <gphoto2/gphoto2.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// Width/height from the first baseline/progressive SOF marker; 0x0 if none.
static void jpeg_dims(const unsigned char *d, unsigned long n, int *w, int *h) {
  *w = *h = 0;
  for (unsigned long i = 2; i + 8 < n; i++)
    if (d[i] == 0xFF && d[i + 1] >= 0xC0 && d[i + 1] <= 0xC2) {
      *h = d[i + 5] << 8 | d[i + 6];
      *w = d[i + 7] << 8 | d[i + 8];
      return;
    }
}

// FNV-1a over the frame, to spot repeated (duplicate) previews.
static unsigned fnv(const unsigned char *d, unsigned long n) {
  unsigned h = 2166136261u;
  while (n--) h = (h ^ *d++) * 16777619u;
  return h;
}

static double now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static int set_cfg(Camera *cam, GPContext *ctx, const char *kv) {
  char key[128];
  const char *eq = strchr(kv, '=');
  if (!eq || eq - kv >= (long)sizeof key) return GP_ERROR_BAD_PARAMETERS;
  memcpy(key, kv, eq - kv);
  key[eq - kv] = 0;
  const char *name = strrchr(key, '/') ? strrchr(key, '/') + 1 : key;  // single_config wants the bare name
  CameraWidget *wd;
  int r = gp_camera_get_single_config(cam, name, &wd, ctx);
  if (r < GP_OK) return r;
  CameraWidgetType type;
  gp_widget_get_type(wd, &type);
  if (type == GP_WIDGET_TOGGLE) {
    int v = atoi(eq + 1);
    r = gp_widget_set_value(wd, &v);
  } else {
    r = gp_widget_set_value(wd, eq + 1);
  }
  if (r >= GP_OK) r = gp_camera_set_single_config(cam, name, wd, ctx);
  gp_widget_free(wd);
  return r;
}

int main(int argc, char **argv) {
  if (argc > 1 && !strcmp(argv[1], "--selftest")) {
    const unsigned char sof[] = {0xFF, 0xD8, 0xFF, 0xC0, 0, 17, 8, 0x02, 0x80, 0x03, 0xC0, 3, 0, 0};
    int w, h;
    jpeg_dims(sof, sizeof sof, &w, &h);
    assert(w == 960 && h == 640);
    jpeg_dims(sof, 4, &w, &h);
    assert(w == 0 && h == 0);
    assert(fnv((const unsigned char *)"a", 1) == 0xe40c292cu);
    puts("selftest ok");
    return 0;
  }
  if (argc < 2) { fprintf(stderr, "usage: %s <seconds> [key=value ...]\n", argv[0]); return 2; }
  double secs = atof(argv[1]);
  GPContext *ctx = gp_context_new();
  Camera *cam;
  gp_camera_new(&cam);
  int r = gp_camera_init(cam, ctx);
  if (r < GP_OK) { fprintf(stderr, "init: %s\n", gp_result_as_string(r)); return 1; }
  for (int i = 2; i < argc; i++) {
    r = set_cfg(cam, ctx, argv[i]);
    fprintf(stderr, "set %s: %s\n", argv[i], r < GP_OK ? gp_result_as_string(r) : "ok");
  }
  CameraFile *f;
  gp_file_new(&f);
  puts("t_ms,bytes,width,height,fnv");
  int errors = 0;
  double t0 = now_ms();
  while (now_ms() - t0 < secs * 1e3) {
    r = gp_camera_capture_preview(cam, f, ctx);
    double t = now_ms() - t0;
    if (r < GP_OK) { errors++; continue; }  // camera busy: count it and retry
    const char *data;
    unsigned long n;
    gp_file_get_data_and_size(f, &data, &n);
    int w, h;
    jpeg_dims((const unsigned char *)data, n, &w, &h);
    printf("%.1f,%lu,%d,%d,%08x\n", t, n, w, h, fnv((const unsigned char *)data, n));
  }
  fprintf(stderr, "errors=%d\n", errors);
  gp_file_unref(f);
  gp_camera_exit(cam, ctx);
  return 0;
}
