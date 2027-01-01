#include "chd_cdreader.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "chd.h"
#include "utf8_file.h"

/* A CD frame in a CHD is 2352 bytes of sector data plus 96 of subcode; DVD "frames" are plain 2048-byte sectors. */
#define CD_FRAME_BYTES 2448
#define DVD_FRAME_BYTES 2048
#define MAX_TRACKS 99
#define MAX_HUNK_BYTES (64u << 20)
#define GD_HIGH_DENSITY_LBA 45000

typedef struct {
  int is_data;
  int data_offset;      /* where the 2048 user bytes start inside a stored frame */
  int pregap_in_file;
  int32_t pregap;
  uint32_t frames;      /* stored frames, pregap included when it is in the file */
  uint32_t pad;         /* unused frames after the track in the CHD */
  uint32_t chd_frame;   /* index of the track's first stored frame in the CHD */
  int32_t start;        /* disc sector of the first stored frame */
  int32_t first;        /* disc sector where the track proper (index 1) starts */
} track_t;

typedef struct {
  FILE* file;
  chd_file* chd;
  uint32_t frame_bytes, frames_per_hunk, total_hunks;
  uint8_t* hunk;
  int64_t hunk_number;
  track_t track;
} track_reader_t;

static int parse_type(const char* type, track_t* t) {
  static const struct { const char* name; int data; int offset; } types[] = {
    { "MODE1", 1, 0 }, { "MODE1_RAW", 1, 16 }, { "MODE2", 1, 8 }, { "MODE2_FORM1", 1, 0 },
    { "MODE2_FORM_MIX", 1, 8 }, { "MODE2_RAW", 1, 24 }, { "MODE2_FORM2", 0, 0 }, { "AUDIO", 0, 0 },
  };
  for (size_t i = 0; i < sizeof(types) / sizeof(types[0]); i++) {
    if (strcmp(type, types[i].name) == 0) { t->is_data = types[i].data; t->data_offset = types[i].offset; return 1; }
  }
  return 0;
}

/* Reads the index-th track entry of the CD metadata. Returns 1 on success, 0 when there is none or it is malformed. */
static int read_track(chd_file* chd, uint32_t index, track_t* t, int* gdrom) {
  char meta[256], type[256], sub[256], pgtype[256], pgsub[256];
  uint32_t length = 0;
  int number = 0, frames = 0, pad = 0, pregap = 0, postgap = 0, fields = 0;

  /* tokens in the metadata can't be longer than the metadata itself, so the 256-byte buffers can't overflow */
  if (chd_get_metadata(chd, CDROM_TRACK_METADATA2_TAG, index, meta, sizeof(meta) - 1, &length, NULL, NULL) == CHDERR_NONE) {
    if (length >= sizeof(meta)) return 0;
    meta[length] = 0;
    fields = sscanf(meta, CDROM_TRACK_METADATA2_FORMAT, &number, type, sub, &frames, &pregap, pgtype, pgsub, &postgap) == 8;
  } else if (chd_get_metadata(chd, GDROM_TRACK_METADATA_TAG, index, meta, sizeof(meta) - 1, &length, NULL, NULL) == CHDERR_NONE ||
             chd_get_metadata(chd, GDROM_OLD_METADATA_TAG, index, meta, sizeof(meta) - 1, &length, NULL, NULL) == CHDERR_NONE) {
    if (length >= sizeof(meta)) return 0;
    meta[length] = 0;
    *gdrom = 1;
    fields = sscanf(meta, GDROM_TRACK_METADATA_FORMAT, &number, type, sub, &frames, &pad, &pregap, pgtype, pgsub, &postgap) == 9;
  } else if (chd_get_metadata(chd, CDROM_TRACK_METADATA_TAG, index, meta, sizeof(meta) - 1, &length, NULL, NULL) == CHDERR_NONE) {
    if (length >= sizeof(meta)) return 0;
    meta[length] = 0;
    pgtype[0] = 0;
    fields = sscanf(meta, CDROM_TRACK_METADATA_FORMAT, &number, type, sub, &frames) == 4;
  }
  if (!fields || number != (int)index + 1 || frames <= 0 || pregap < 0 || pad < 0 || !parse_type(type, t))
    return 0;

  t->pregap = pregap;
  t->pregap_in_file = pregap > 0 && pgtype[0] == 'V';
  t->frames = (uint32_t)frames;
  t->pad = *gdrom ? (uint32_t)pad : ((uint32_t)frames + 3) / 4 * 4 - (uint32_t)frames;  /* chdman pads CD tracks to 4 frames */
  return 1;
}

/* Where each track sits on the disc, in the same sector numbering ISO 9660 extents use. Returns 0 on overflow. */
static int layout(track_t* tracks, int count, int gdrom) {
  int64_t position = 0;
  uint64_t chd_frame = 0;
  for (int i = 0; i < count; i++) {
    track_t* t = &tracks[i];
    int64_t in_file = t->pregap_in_file ? (int64_t)t->pregap : 0;
    if (i == 0) position = -in_file;      /* sector 0 is where the first track proper starts */
    else if (!t->pregap_in_file) position += (int64_t)t->pregap;
    int64_t first = position + in_file;
    if (gdrom && i == 2) first = GD_HIGH_DENSITY_LBA;
    int64_t start = first - in_file;
    if (first < 0 || first > INT32_MAX || start < INT32_MIN || start > INT32_MAX || chd_frame > UINT32_MAX)
      return 0;
    t->first = (int32_t)first;
    t->start = (int32_t)start;
    t->chd_frame = (uint32_t)chd_frame;
    position = start + (int64_t)t->frames;
    chd_frame += (uint64_t)t->frames + (uint64_t)t->pad;
    if (position > INT32_MAX || chd_frame > UINT32_MAX) return 0;
  }
  return 1;
}

static void close_track(void* track_handle) {
  track_reader_t* h = (track_reader_t*)track_handle;
  if (!h) return;
  if (h->chd) chd_close(h->chd);
  if (h->file) fclose(h->file);
  free(h->hunk);
  free(h);
}

static void* open_track(const char* path, uint32_t wanted, const rc_hash_iterator_t* iterator) {
  (void)iterator;
  if (!path) return NULL;
  /* Not chd_open: on Windows it takes the path in the ANSI code page. */
  FILE* file = utf8_fopen(path);
  chd_file* chd = NULL;
  if (!file) return NULL;
  if (chd_open_file(file, CHD_OPEN_READ, NULL, &chd) != CHDERR_NONE) { fclose(file); return NULL; }

  track_reader_t* h = (track_reader_t*)calloc(1, sizeof(track_reader_t));
  if (!h) { chd_close(chd); fclose(file); return NULL; }
  h->file = file;
  h->chd = chd;
  h->hunk_number = -1;

  const chd_header* header = chd_get_header(chd);
  h->total_hunks = header->totalhunks;
  track_t tracks[MAX_TRACKS];
  int count = 0, gdrom = 0;
  memset(tracks, 0, sizeof(tracks));

  if (chd_get_metadata(chd, DVD_METADATA_TAG, 0, NULL, 0, NULL, NULL, NULL) == CHDERR_NONE) {
    uint64_t sectors = header->logicalbytes / DVD_FRAME_BYTES;
    if (sectors > UINT32_MAX) { close_track(h); return NULL; }
    h->frame_bytes = DVD_FRAME_BYTES;
    tracks[0].is_data = 1;
    tracks[0].frames = (uint32_t)sectors;
    count = 1;
  } else {
    h->frame_bytes = CD_FRAME_BYTES;
    while (count < MAX_TRACKS && read_track(chd, (uint32_t)count, &tracks[count], &gdrom)) count++;
    if (!layout(tracks, count, gdrom)) { close_track(h); return NULL; }
  }

  int pick = -1;
  if (wanted == RC_HASH_CDTRACK_FIRST_OF_SECOND_SESSION) {
    /* Multi-session CHDs (e.g. Jaguar CD) start session 2 with a large leadout+leadin pregap (>= 11400 frames);
     * fall back to track 2 when track 1 is an audio track. */
    for (int i = 1; i < count; i++) {
      if (tracks[i].pregap >= 11400) { pick = i; break; }
    }
    if (pick < 0 && count >= 2 && !tracks[0].is_data) pick = 1;
  } else {
    for (int i = 0; i < count; i++) {
      if (wanted == RC_HASH_CDTRACK_FIRST_DATA ? (pick < 0 && tracks[i].is_data) :
          wanted == RC_HASH_CDTRACK_LAST ? 1 :
          wanted == RC_HASH_CDTRACK_LARGEST ? (pick < 0 || tracks[i].frames > tracks[pick].frames) :
          wanted == (uint32_t)i + 1)
        pick = i;
    }
  }
  if (pick < 0 || header->hunkbytes == 0 || header->hunkbytes > MAX_HUNK_BYTES || header->hunkbytes % h->frame_bytes != 0) { close_track(h); return NULL; }

  h->track = tracks[pick];
  h->frames_per_hunk = header->hunkbytes / h->frame_bytes;
  h->hunk = (uint8_t*)malloc(header->hunkbytes);
  if (!h->hunk) { close_track(h); return NULL; }
  return h;
}

static uint32_t first_track_sector(void* track_handle) {
  track_reader_t* h = (track_reader_t*)track_handle;
  return h ? (uint32_t)h->track.first : 0;
}

static size_t read_sector(void* track_handle, uint32_t sector, void* buffer, size_t requested_bytes) {
  track_reader_t* h = (track_reader_t*)track_handle;
  uint8_t* out = (uint8_t*)buffer;
  size_t total = 0;
  if (!h || !buffer) return 0;

  for (int64_t lba = sector; requested_bytes > 0; lba++) {
    int64_t index = lba - h->track.start;
    if (index < 0 || index >= (int64_t)h->track.frames) break;

    int64_t frame = (int64_t)h->track.chd_frame + index;
    int64_t hunk = frame / h->frames_per_hunk;
    if (hunk < 0 || (uint64_t)hunk >= h->total_hunks) break;
    if (hunk != h->hunk_number) {
      if (chd_read(h->chd, (uint32_t)hunk, h->hunk) != CHDERR_NONE) { h->hunk_number = -1; break; }
      h->hunk_number = hunk;
    }

    size_t sector_bytes = h->track.is_data ? 2048 : (h->frame_bytes >= 2352 ? 2352 : h->frame_bytes);
    size_t count = requested_bytes < sector_bytes ? requested_bytes : sector_bytes;
    memcpy(out + total, h->hunk + (frame % h->frames_per_hunk) * h->frame_bytes + h->track.data_offset, count);
    total += count;
    requested_bytes -= count;
  }
  return total;
}

void chd_cdreader_install(rc_hash_iterator_t* iterator) {
  rc_hash_cdreader_t* reader = &iterator->callbacks.cdreader;
  reader->open_track = NULL;
  reader->open_track_iterator = open_track;
  reader->read_sector = read_sector;
  reader->close_track = close_track;
  reader->first_track_sector = first_track_sector;
}

struct chd_image {
  FILE* file;
  chd_file* chd;
  uint8_t* hunk;
  int64_t hunk_number;  /* the one in `hunk`, or -1 */
  uint64_t size;
  uint32_t hunk_bytes;
  uint32_t total_hunks;
};

chd_image_t* chd_image_open(const char* path) {
  if (!path) return NULL;
  /* Not chd_open: on Windows it takes the path in the ANSI code page. */
  FILE* file = utf8_fopen(path);
  chd_file* chd = NULL;
  if (!file) return NULL;
  if (chd_open_file(file, CHD_OPEN_READ, NULL, &chd) != CHDERR_NONE) { fclose(file); return NULL; }
  const chd_header* header = chd_get_header(chd);
  chd_image_t* image = NULL;
  /* A CD's frames are 2448 bytes, so its hunks aren't whole sectors. */
  if (header->hunkbytes != 0 && header->hunkbytes <= MAX_HUNK_BYTES && header->hunkbytes % DVD_FRAME_BYTES == 0) image = (chd_image_t*)calloc(1, sizeof(chd_image_t));
  if (!image) { chd_close(chd); fclose(file); return NULL; }
  image->file = file;
  image->chd = chd;
  image->hunk_number = -1;
  image->size = header->logicalbytes;
  image->hunk_bytes = header->hunkbytes;
  image->total_hunks = header->totalhunks;
  image->hunk = (uint8_t*)malloc(header->hunkbytes);
  if (!image->hunk) { chd_image_close(image); return NULL; }
  return image;
}

size_t chd_image_read(chd_image_t* image, uint64_t offset, void* buffer, size_t count) {
  size_t total = 0;
  if (!image || !buffer) return 0;
  while (total < count && offset < image->size) {
    uint64_t hunk = offset / image->hunk_bytes;
    size_t skip = (size_t)(offset % image->hunk_bytes), part = image->hunk_bytes - skip;
    if (hunk >= image->total_hunks) break;
    if ((int64_t)hunk != image->hunk_number) {
      image->hunk_number = -1;
      if (chd_read(image->chd, (uint32_t)hunk, image->hunk) != CHDERR_NONE) break;
      image->hunk_number = (int64_t)hunk;
    }
    if (part > count - total) part = count - total;
    if (part > image->size - offset) part = (size_t)(image->size - offset);
    memcpy((uint8_t*)buffer + total, image->hunk + skip, part);
    total += part;
    offset += part;
  }
  return total;
}

void chd_image_close(chd_image_t* image) {
  if (!image) return;
  if (image->chd) chd_close(image->chd);
  if (image->file) fclose(image->file);
  free(image->hunk);
  free(image);
}
