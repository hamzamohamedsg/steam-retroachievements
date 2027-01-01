#include "sevenzip_reader.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

#include "7z.h"
#include "7zCrc.h"
#include "utf8_file.h"

#define LOOK_BUFFER_BYTES ((size_t)1 << 18)

typedef struct {
  ISeekInStream vt;
  FILE* file;
} file_stream_t;

static SRes stream_read(ISeekInStreamPtr p, void* buffer, size_t* size) {
  file_stream_t* stream = Z7_CONTAINER_FROM_VTBL(p, file_stream_t, vt);
  *size = fread(buffer, 1, *size, stream->file);
  return ferror(stream->file) ? SZ_ERROR_READ : SZ_OK;
}

static SRes stream_seek(ISeekInStreamPtr p, Int64* position, ESzSeek origin) {
  file_stream_t* stream = Z7_CONTAINER_FROM_VTBL(p, file_stream_t, vt);
  int whence = origin == SZ_SEEK_SET ? SEEK_SET : origin == SZ_SEEK_CUR ? SEEK_CUR : SEEK_END;
  if (utf8_fseek(stream->file, *position, whence) != 0) return SZ_ERROR_READ;
  *position = utf8_ftell(stream->file);
  return *position < 0 ? SZ_ERROR_READ : SZ_OK;
}

/* Headers declare their own sizes, so every allocation is capped: this is what stops a hostile archive. */
typedef struct {
  ISzAlloc vt;
  size_t limit;
} capped_alloc_t;

static void* capped_malloc(ISzAllocPtr p, size_t size) {
  const capped_alloc_t* alloc = Z7_CONTAINER_FROM_VTBL(p, capped_alloc_t, vt);
  return size == 0 || size > alloc->limit ? NULL : malloc(size);
}

static void capped_free(ISzAllocPtr p, void* address) {
  (void)p;
  free(address);
}

void sevenzip_init(void) {
  CrcGenerateTable();
}

static int is_macos_metadata_utf16(const uint16_t* name, size_t len) {
  /* Skip __MACOSX/, ._*, and .DS_Store sidecars Finder adds to archives. */
  static const char macosx[] = "__MACOSX";
  if (len >= 9) {
    int match = 1;
    for (size_t i = 0; i < 8; i++) if (name[i] != (uint16_t)macosx[i]) { match = 0; break; }
    if (match && (name[8] == '/' || name[8] == '\\')) return 1;
  }
  size_t leaf = 0;
  for (size_t i = 0; i < len; i++) if (name[i] == '/' || name[i] == '\\') leaf = i + 1;
  size_t leaf_len = len - leaf;
  if (leaf_len >= 2 && name[leaf] == '.' && name[leaf + 1] == '_') return 1;
  static const char ds_store[] = ".DS_Store";
  if (leaf_len == 9) {
    int match = 1;
    for (size_t i = 0; i < 9; i++) if (name[leaf + i] != (uint16_t)ds_store[i]) { match = 0; break; }
    if (match) return 1;
  }
  return 0;
}

static int is_doc_markdown_utf16(const uint16_t* name, size_t leaf, size_t dot) {
  static const char* const docs[] = {
    "readme", "changelog", "changes", "license", "licence", "history", "notes", "credits", "info", "manual",
    "contributing", "todo", "authors", NULL
  };
  size_t stem_len = dot - leaf;
  if (stem_len == 0 || stem_len >= 16) return 0;
  char stem[16];
  for (size_t i = 0; i < stem_len; i++) {
    if (name[leaf + i] > 127) return 0;
    stem[i] = (char)tolower((unsigned char)name[leaf + i]);
  }
  stem[stem_len] = '\0';
  for (int i = 0; docs[i]; i++) if (strcmp(stem, docs[i]) == 0) return 1;
  return 0;
}

static int ext_priority_utf16(const uint16_t* name, size_t len) {
  if (len == 0) return 1;
  size_t leaf = 0;
  for (size_t i = 0; i < len; i++) if (name[i] == '/' || name[i] == '\\') leaf = i + 1;
  size_t dot = len;
  for (size_t i = leaf; i < len; i++) if (name[i] == '.') dot = i;
  if (dot >= len - 1) return 1;
  char ext[16];
  size_t ext_len = 0;
  for (size_t i = dot + 1; i < len && ext_len < sizeof(ext) - 1; i++) {
    if (name[i] > 127) return 1;
    ext[ext_len++] = (char)tolower((unsigned char)name[i]);
  }
  ext[ext_len] = '\0';
  /* .md is both Markdown (README.md) and Mega Drive ROMs; only doc-named .md files count as junk. */
  if (strcmp(ext, "md") == 0 && is_doc_markdown_utf16(name, leaf, dot)) return 0;
  static const char* const junk[] = {
    "txt", "nfo", "pdf", "jpg", "jpeg", "png", "gif", "bmp", "webp", "svg",
    "xml", "json", "html", "htm", "url", "ini", "cfg", "log", "sfv", "md5", "sha1",
    "ips", "bps", "ups", "xdelta", "sav", "srm", "cht", "cue", "m3u", "gdi", NULL
  };
  for (int i = 0; junk[i]; i++) if (strcmp(ext, junk[i]) == 0) return 0;
  static const char* const roms[] = {
    "nes", "unf", "unif", "fds", "sfc", "smc", "fig", "swc", "bs", "gb", "gbc", "gba",
    "nds", "dsi", "3ds", "cci", "cxi", "cia", "z64", "n64", "v64", "ndd", "md", "gen",
    "smd", "32x", "sms", "gg", "sg", "pce", "sgx", "lnx", "ngp", "ngc", "j64", "jag",
    "min", "a26", "a52", "a78", "vb", "rom", "mx1", "mx2", "dsk", "d64", "t64", "prg",
    "crt", "p", "tzx", "adf", "hdf", "st", "sna", "cdt", "col", "int", "vec", "d88",
    "ws", "wsc", "chf", "tap", "z80", "mgw", "sv", "2d", "tic", "k7", "fd", "sap",
    "m5", "m7", "hex", "wasm", "8xp", "8xk", "uze", "neo", "wad", "dol", "gcm", "pbp",
    "iso", "bin", "chd", "rvz", NULL
  };
  for (int i = 0; roms[i]; i++) if (strcmp(ext, roms[i]) == 0) return 2;
  return 1;
}

int sevenzip_first_file(const char* path, size_t limit, uint16_t** name, size_t* name_length, uint8_t** data, size_t* size) {
  file_stream_t stream;
  capped_alloc_t alloc;
  CLookToRead2 look;
  CSzArEx db;
  UInt32 index, best_index = 0;
  int found = 0, has_best = 0, best_priority = -1;
  UInt64 best_size = 0;
  uint16_t* best_utf16 = NULL;
  size_t best_len = 0;

  if (!path || !name || !name_length || !data || !size) return 0;

  stream.vt.Read = stream_read;
  stream.vt.Seek = stream_seek;
  stream.file = utf8_fopen(path);
  if (!stream.file) return 0;

  alloc.vt.Alloc = capped_malloc;
  alloc.vt.Free = capped_free;
  alloc.limit = limit;

  LookToRead2_CreateVTable(&look, False);
  look.realStream = &stream.vt;
  look.bufSize = LOOK_BUFFER_BYTES;
  look.buf = (Byte*)malloc(LOOK_BUFFER_BYTES);
  LookToRead2_INIT(&look)
  SzArEx_Init(&db);

  if (look.buf && SzArEx_Open(&db, &look.vt, &alloc.vt, &alloc.vt) == SZ_OK) {
    /* Scan all file headers first so readme/cover/patch entries never shadow the ROM. */
    for (index = 0; index < db.NumFiles; index++) {
      UInt64 file_size;
      if (SzArEx_IsDir(&db, index)) continue;
      file_size = SzArEx_GetFileSize(&db, index);
      if (file_size == 0) continue;

      size_t length = SzArEx_GetFileNameUtf16(&db, index, NULL);  /* includes the terminator */
      uint16_t* utf16 = length ? (uint16_t*)malloc(length * sizeof(uint16_t)) : NULL;
      if (!utf16) break;
      SzArEx_GetFileNameUtf16(&db, index, utf16);
      if (is_macos_metadata_utf16(utf16, length - 1)) {
        free(utf16);
        continue;
      }
      int prio = ext_priority_utf16(utf16, length - 1);
      if (!has_best || prio > best_priority) {
        free(best_utf16);
        has_best = 1;
        best_index = index;
        best_priority = prio;
        best_size = file_size;
        best_utf16 = utf16;
        best_len = length - 1;
      } else {
        free(utf16);
      }
    }

    if (has_best && best_size <= limit && best_utf16) {
      UInt32 block = 0xFFFFFFFF;
      Byte* output = NULL;
      size_t output_size = 0, offset = 0, processed = 0;
      if (SzArEx_Extract(&db, &look.vt, best_index, &block, &output, &output_size, &offset, &processed, &alloc.vt, &alloc.vt) == SZ_OK && output && processed > 0 && offset <= output_size && processed <= output_size - offset) {
        if (offset > 0) memmove(output, output + offset, processed);
        *name = best_utf16;
        *name_length = best_len;
        *data = output;
        *size = processed;
        best_utf16 = NULL;
        found = 1;
      } else {
        free(output);
      }
    }
    free(best_utf16);
  }

  SzArEx_Free(&db, &alloc.vt);
  free(look.buf);
  fclose(stream.file);
  return found;
}
