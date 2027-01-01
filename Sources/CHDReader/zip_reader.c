/* The same switches Package.swift builds libchdr's miniz.c with: MINIZ_NO_TIME changes mz_zip_archive_file_stat's layout. */
#define MINIZ_NO_DEFLATE_APIS
#define MINIZ_NO_STDIO
#define MINIZ_NO_TIME
#include "zip_reader.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

#include "../../Vendor/libchdr/deps/miniz-3.1.2/miniz.h"

static int is_doc_markdown_ascii(const char* name, const char* dot) {
  static const char* const docs[] = {
    "readme", "changelog", "changes", "license", "licence", "history", "notes", "credits", "info", "manual",
    "contributing", "todo", "authors", NULL
  };
  size_t stem_len = (size_t)(dot - name);
  if (stem_len == 0 || stem_len >= 16) return 0;
  char stem[16];
  for (size_t i = 0; i < stem_len; i++) stem[i] = (char)tolower((unsigned char)name[i]);
  stem[stem_len] = '\0';
  for (int i = 0; docs[i]; i++) if (strcmp(stem, docs[i]) == 0) return 1;
  return 0;
}

static int ext_priority_ascii(const char* name) {
  const char* dot = strrchr(name, '.');
  if (!dot || dot[1] == '\0') return 1;
  char ext[16];
  size_t len = 0;
  for (const char* p = dot + 1; *p && len < sizeof(ext) - 1; p++) {
    if (*p == '/' || *p == '\\') return 1;
    ext[len++] = (char)tolower((unsigned char)*p);
  }
  ext[len] = '\0';
  /* .md is both Markdown (README.md) and Mega Drive ROMs; only doc-named .md files count as junk. */
  if (strcmp(ext, "md") == 0 && is_doc_markdown_ascii(name, dot)) return 0;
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

int zip_first_file(const void* zip, size_t zip_size, size_t limit, char** name, uint8_t** data, size_t* size) {
  mz_zip_archive archive;
  mz_uint index, best_index = 0;
  int found = 0, has_best = 0, best_priority = -1;
  mz_uint64 best_size = 0;
  char best_name[512];

  memset(&archive, 0, sizeof(archive));
  if (!zip || !name || !data || !size || !mz_zip_reader_init_mem(&archive, zip, zip_size, 0)) return 0;

  /* Pick the best ROM entry across headers first so readme/cover/patch files never shadow the ROM. */
  for (index = 0; index < mz_zip_reader_get_num_files(&archive); index++) {
    mz_zip_archive_file_stat stat;
    if (mz_zip_reader_is_file_a_directory(&archive, index)) continue;
    if (!mz_zip_reader_file_stat(&archive, index, &stat)) break;
    /* Finder includes these sidecars in archives, sometimes before the actual cartridge. */
    const char* slash = strrchr(stat.m_filename, '/');
    const char* backslash = strrchr(stat.m_filename, '\\');
    const char* sep = slash && backslash ? (slash > backslash ? slash : backslash) : (slash ? slash : backslash);
    const char* leaf = sep ? sep + 1 : stat.m_filename;
    if (!stat.m_uncomp_size || !strncmp(stat.m_filename, "__MACOSX/", 9) || !strncmp(stat.m_filename, "__MACOSX\\", 9) ||
        !strncmp(leaf, "._", 2) || !strcmp(leaf, ".DS_Store")) continue;
    int prio = ext_priority_ascii(leaf);
    if (!has_best || prio > best_priority) {
      has_best = 1;
      best_index = index;
      best_priority = prio;
      best_size = stat.m_uncomp_size;
      strncpy(best_name, stat.m_filename, sizeof(best_name) - 1);
      best_name[sizeof(best_name) - 1] = '\0';
    }
  }

  /* The header states the size, so this check comes before anything is allocated for it. */
  if (has_best && best_size <= limit) {
    size_t length = 0;
    void* out = mz_zip_reader_extract_to_heap(&archive, best_index, &length, 0);
    char* copy = (char*)malloc(strlen(best_name) + 1);
    if (out && copy) {
      strcpy(copy, best_name);
      *name = copy;
      *data = (uint8_t*)out;
      *size = length;
      found = 1;
    } else {
      free(out);
      free(copy);
    }
  }

  mz_zip_reader_end(&archive);
  return found;
}
