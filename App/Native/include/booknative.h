// The only door between Swift and the C and C++ libraries that read DjVu, CHM and archives.
// Everything returned as a pointer to bytes or text is the caller's: give it back with bn_free.
#ifndef BOOKNATIVE_H
#define BOOKNATIVE_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

void bn_free(void *memory);

// DjVu (DjVuLibre). Pages count from 0. One thread at a time per file.
typedef struct bn_djvu bn_djvu;
bn_djvu *bn_djvu_open(const char *path);
void bn_djvu_close(bn_djvu *file);
int bn_djvu_pages(const bn_djvu *file);
// The hidden text: one line of the page per line, an empty line between blocks. NULL without a text layer.
char *bn_djvu_text(bn_djvu *file, int page);
// The page as a picture, top row first, never larger than the page itself. channels: 1 (grey) or 3 (RGB).
unsigned char *bn_djvu_render(bn_djvu *file, int page, int long_side, int *width, int *height, int *channels);
// "page<TAB>title<LF>" for every entry of the table of contents, in order. NULL without one.
char *bn_djvu_outline(bn_djvu *file);

// CHM (CHMLib).
typedef struct bn_chm bn_chm;
bn_chm *bn_chm_open(const char *path);
void bn_chm_close(bn_chm *file);
// The paths inside, one per line, each with a leading slash.
char *bn_chm_names(bn_chm *file);
unsigned char *bn_chm_read(bn_chm *file, const char *path, size_t limit, size_t *length);

// RAR, 7z, TAR, ZIP and the rest (the system's libarchive, looked up when it is needed).
typedef struct bn_archive bn_archive;
bn_archive *bn_archive_open(const char *path);
void bn_archive_close(bn_archive *archive);
// 1: there is a next entry, 0: the end, -1: damaged or a kind it can't read, -2: it needs a password.
// `name` is valid until the next call.
int bn_archive_next(bn_archive *archive, const char **name, int *is_file, int *locked);
// How many bytes came (0 at the entry's end), -1 when it can't be unpacked, -2 when it needs a password.
long bn_archive_read(bn_archive *archive, void *buffer, size_t size);
const char *bn_archive_version(void);

#ifdef __cplusplus
}
#endif

#endif
