#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

// One document per capture, confined to the AppKit thread. Top-left pixel coordinates.
typedef struct Ink Ink;
typedef struct { float left, top, right, bottom; } Area;
typedef void (*Paint)(void *target, uint32_t tool, float x, float y, float x2, float y2, float width, float endWidth, size_t number);
Ink *ink_new(float width, float height, float scale);
void ink_free(Ink *);
Area ink_area(Ink *);
void ink_select(Ink *, Area, bool blank);
bool ink_blank(Ink *);
uint8_t ink_edge(Ink *, float x, float y);
void ink_resize(Ink *, uint8_t edge, float x, float y);
void ink_begin(Ink *, uint32_t tool, float x, float y, float pressure, uint32_t time);
void ink_move(Ink *, float x, float y, float pressure, uint32_t time);
void ink_finish(Ink *, bool discard);
void ink_history(Ink *, int32_t direction);
// Clear the raster when this returns true. Flush stable ink before drawing transient ink.
bool ink_invalidated(Ink *);
void ink_flush(Ink *, void *target, Paint paint);
void ink_preview(Ink *, void *target, Paint paint);
