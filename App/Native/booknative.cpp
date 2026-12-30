#include "booknative.h"

#include <chm_lib.h>
#include <ddjvuapi.h>
#include <miniexp.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <dlfcn.h>
#include <string>
#include <unistd.h>
#include <xlocale.h>

namespace {

char *copied(const std::string &text) {
    char *out = static_cast<char *>(malloc(text.size() + 1));
    if (out) memcpy(out, text.c_str(), text.size() + 1);
    return out;
}

double seconds() {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return double(t.tv_sec) + double(t.tv_nsec) / 1e9;
}

void drain(ddjvu_context_t *context) {
    while (ddjvu_message_peek(context)) ddjvu_message_pop(context);
}

// DjVuLibre decodes on threads of its own. A damaged file must not make the app wait for ever.
template <typename Done> bool settled(ddjvu_context_t *context, Done done) {
    const double end = seconds() + 60;
    for (;;) {
        drain(context);
        if (done()) return true;
        if (seconds() > end) return false;
        usleep(1000);
    }
}

bool is_zone(const char *name, const char *kind) { return name && strcmp(name, kind) == 0; }

void flatten(miniexp_t zone, int depth, std::string &out) {
    if (depth > 12 || !miniexp_consp(zone)) return;
    const char *kind = miniexp_symbolp(miniexp_car(zone)) ? miniexp_to_name(miniexp_car(zone)) : nullptr;
    miniexp_t rest = zone;
    // The kind of zone and its four coordinates stand in front of what it holds.
    for (int i = 0; i < 5 && miniexp_consp(rest); i++) rest = miniexp_cdr(rest);
    bool words = false;
    for (; miniexp_consp(rest); rest = miniexp_cdr(rest)) {
        miniexp_t item = miniexp_car(rest);
        if (miniexp_stringp(item)) {
            if (words) out += ' ';
            // The marks DjVu itself puts after a column, a region and a paragraph become an empty line.
            for (const char *c = miniexp_to_str(item); c && *c; c++) {
                if (*c == 013 || *c == 035 || *c == 037) out += "\n\n";
                else out += *c;
            }
            words = true;
        } else {
            flatten(item, depth + 1, out);
        }
    }
    if (words) out += is_zone(kind, "word") || is_zone(kind, "char") ? " " : "\n";
    if (is_zone(kind, "para") || is_zone(kind, "region") || is_zone(kind, "column")) out += "\n";
}

void walk(ddjvu_document_t *document, miniexp_t list, int depth, std::string &out) {
    if (depth > 12) return;
    for (; miniexp_consp(list); list = miniexp_cdr(list)) {
        miniexp_t item = miniexp_car(list);
        if (!miniexp_consp(item)) continue;
        miniexp_t title = miniexp_car(item), link = miniexp_cadr(item);
        if (miniexp_stringp(title) && miniexp_stringp(link)) {
            const char *target = miniexp_to_str(link);
            if (target && target[0] == '#') {
                const int page = ddjvu_document_search_pageno(document, target + 1);
                if (page >= 0) {
                    std::string name = miniexp_to_str(title);
                    for (char &c : name) if (c == '\t' || c == '\n' || c == '\r') c = ' ';
                    out += std::to_string(page) + "\t" + name + "\n";
                }
            }
        }
        walk(document, miniexp_cddr(item), depth + 1, out);
    }
}

} // namespace

void bn_free(void *memory) { free(memory); }

// MARK: DjVu

struct bn_djvu {
    ddjvu_context_t *context = nullptr;
    ddjvu_document_t *document = nullptr;
    int pages = 0;
};

bn_djvu *bn_djvu_open(const char *path) {
    // It would otherwise start a decoder on anything and only complain later.
    FILE *f = fopen(path, "rb");
    if (!f) return nullptr;
    char magic[16] = {0};
    const size_t got = fread(magic, 1, sizeof magic, f);
    fclose(f);
    if (got < 16 || memcmp(magic, "AT&TFORM", 8) != 0) return nullptr;

    bn_djvu *d = new bn_djvu;
    d->context = ddjvu_context_create("enforcement");
    if (d->context) {
        ddjvu_cache_set_size(d->context, 8ul << 20);
        d->document = ddjvu_document_create_by_filename_utf8(d->context, path, 0);
    }
    if (!d->document || !settled(d->context, [&] { return bool(ddjvu_document_decoding_done(d->document)); }) ||
        ddjvu_document_decoding_error(d->document) || (d->pages = ddjvu_document_get_pagenum(d->document)) < 1) {
        bn_djvu_close(d);
        return nullptr;
    }
    return d;
}

void bn_djvu_close(bn_djvu *d) {
    if (!d) return;
    if (d->document) ddjvu_document_release(d->document);
    if (d->context) ddjvu_context_release(d->context);
    delete d;
}

int bn_djvu_pages(const bn_djvu *d) { return d ? d->pages : 0; }

char *bn_djvu_text(bn_djvu *d, int page) {
    if (!d || page < 0 || page >= d->pages) return nullptr;
    miniexp_t text = miniexp_dummy;
    const bool ready = settled(d->context, [&] {
        text = ddjvu_document_get_pagetext(d->document, page, "line");
        return text != miniexp_dummy;
    });
    if (!ready || !miniexp_consp(text)) return nullptr;
    std::string out;
    flatten(text, 0, out);
    ddjvu_miniexp_release(d->document, text);
    return out.find_first_not_of(" \n") == std::string::npos ? nullptr : copied(out);
}

unsigned char *bn_djvu_render(bn_djvu *d, int page, int long_side, int *width, int *height, int *channels) {
    if (!d || page < 0 || page >= d->pages || long_side < 16) return nullptr;
    ddjvu_page_t *p = ddjvu_page_create_by_pageno(d->document, page);
    if (!p) return nullptr;
    unsigned char *pixels = nullptr;
    const bool ready = settled(d->context, [&] { return bool(ddjvu_page_decoding_done(p)); });
    const int w = ddjvu_page_get_width(p), h = ddjvu_page_get_height(p);
    if (ready && !ddjvu_page_decoding_error(p) && w > 0 && h > 0 && w <= 65535 && h <= 65535) {
        const double scale = std::min(1.0, double(long_side) / double(std::max(w, h)));
        const int rw = std::max(1, int(std::lround(w * scale))), rh = std::max(1, int(std::lround(h * scale)));
        const bool grey = ddjvu_page_get_type(p) == DDJVU_PAGETYPE_BITONAL;
        const size_t row = size_t(rw) * (grey ? 1 : 3);
        pixels = static_cast<unsigned char *>(malloc(row * size_t(rh)));
        if (pixels) {
            // A page with no layers at all is a blank sheet.
            memset(pixels, 0xFF, row * size_t(rh));
            ddjvu_format_t *format = ddjvu_format_create(grey ? DDJVU_FORMAT_GREY8 : DDJVU_FORMAT_RGB24, 0, nullptr);
            ddjvu_format_set_row_order(format, 1);
            ddjvu_rect_t all;
            all.x = 0;
            all.y = 0;
            all.w = (unsigned int)rw;
            all.h = (unsigned int)rh;
            ddjvu_page_render(p, DDJVU_RENDER_COLOR, &all, &all, format, row, reinterpret_cast<char *>(pixels));
            ddjvu_format_release(format);
            *width = rw;
            *height = rh;
            *channels = grey ? 1 : 3;
        }
    }
    ddjvu_page_release(p);
    drain(d->context);
    return pixels;
}

char *bn_djvu_outline(bn_djvu *d) {
    if (!d) return nullptr;
    miniexp_t outline = miniexp_dummy;
    const bool ready = settled(d->context, [&] {
        outline = ddjvu_document_get_outline(d->document);
        return outline != miniexp_dummy;
    });
    if (!ready || !miniexp_consp(outline)) return nullptr;
    std::string out;
    walk(d->document, miniexp_cdr(outline), 0, out);
    ddjvu_miniexp_release(d->document, outline);
    return out.empty() ? nullptr : copied(out);
}

// MARK: CHM

struct bn_chm { struct chmFile *file; };

bn_chm *bn_chm_open(const char *path) {
    struct chmFile *file = chm_open(path);
    return file ? new bn_chm{file} : nullptr;
}

void bn_chm_close(bn_chm *c) {
    if (!c) return;
    chm_close(c->file);
    delete c;
}

static int add_name(struct chmFile *, struct chmUnitInfo *unit, void *names) {
    std::string *out = static_cast<std::string *>(names);
    if (out->size() > (32u << 20)) return CHM_ENUMERATOR_FAILURE;
    *out += unit->path;
    *out += '\n';
    return CHM_ENUMERATOR_CONTINUE;
}

char *bn_chm_names(bn_chm *c) {
    if (!c) return nullptr;
    std::string names;
    chm_enumerate(c->file, CHM_ENUMERATE_NORMAL | CHM_ENUMERATE_FILES, add_name, &names);
    return names.empty() ? nullptr : copied(names);
}

unsigned char *bn_chm_read(bn_chm *c, const char *path, size_t limit, size_t *length) {
    *length = 0;
    struct chmUnitInfo unit;
    if (!c || strlen(path) > CHM_MAX_PATHLEN || chm_resolve_object(c->file, path, &unit) != CHM_RESOLVE_SUCCESS) return nullptr;
    if (unit.length > limit) return nullptr;
    unsigned char *bytes = static_cast<unsigned char *>(malloc(size_t(unit.length) + 1));
    if (!bytes) return nullptr;
    size_t done = 0;
    while (done < unit.length) {
        const long long got = chm_retrieve_object(c->file, &unit, bytes + done, done, (long long)(unit.length - done));
        if (got <= 0) break;
        done += size_t(got);
    }
    *length = done;
    return bytes;
}

// MARK: Archives

// libarchive is part of iOS and macOS, but its headers are not in the SDK, so the few calls needed are looked up by name.
struct archive;
struct archive_entry;

namespace {

struct Libarchive {
    struct archive *(*make)(void) = nullptr;
    int (*filters)(struct archive *) = nullptr;
    int (*formats)(struct archive *) = nullptr;
    int (*open)(struct archive *, const char *, size_t) = nullptr;
    int (*next)(struct archive *, struct archive_entry **) = nullptr;
    ssize_t (*read)(struct archive *, void *, size_t) = nullptr;
    int (*release)(struct archive *) = nullptr;
    const char *(*name8)(struct archive_entry *) = nullptr;
    const char *(*name)(struct archive_entry *) = nullptr;
    unsigned short (*kind)(struct archive_entry *) = nullptr;
    int (*encrypted)(struct archive_entry *) = nullptr;
    int (*anyEncrypted)(struct archive *) = nullptr;
    const char *(*error)(struct archive *) = nullptr;
    const char *(*version)(void) = nullptr;
    bool ready = false;

    template <typename F> void find(void *library, const char *symbol, F &call) {
        call = reinterpret_cast<F>(dlsym(library, symbol));
    }

    Libarchive() {
        void *library = dlopen("/usr/lib/libarchive.2.dylib", RTLD_LAZY | RTLD_LOCAL);
        if (!library) return;
        find(library, "archive_read_new", make);
        find(library, "archive_read_support_filter_all", filters);
        find(library, "archive_read_support_format_all", formats);
        find(library, "archive_read_open_filename", open);
        find(library, "archive_read_next_header", next);
        find(library, "archive_read_data", read);
        find(library, "archive_read_free", release);
        find(library, "archive_entry_pathname_utf8", name8);
        find(library, "archive_entry_pathname", name);
        find(library, "archive_entry_filetype", kind);
        find(library, "archive_entry_is_encrypted", encrypted);
        find(library, "archive_read_has_encrypted_entries", anyEncrypted);
        find(library, "archive_error_string", error);
        find(library, "archive_version_string", version);
        ready = make && filters && formats && open && next && read && release && name && kind;
    }
};

const Libarchive &library() {
    static const Libarchive shared;
    return shared;
}

// libarchive passes names through the thread's own alphabet, and an app starts with plain ASCII: without this every
// letter beyond it is lost.
struct Utf8Names {
    locale_t before;
    Utf8Names() : before(uselocale(utf8())) {}
    ~Utf8Names() { uselocale(before); }

    static locale_t utf8() {
        static const locale_t shared = [] {
            for (const char *name : {"UTF-8", "en_US.UTF-8", "C.UTF-8"})
                if (locale_t found = newlocale(LC_CTYPE_MASK, name, nullptr)) return found;
            return locale_t(nullptr);
        }();
        return shared;
    }
};

// libarchive's RAR5 reader does not say that a file is encrypted, it only fails on it; the file's own header does.
// Walks the headers alone, laid out as in https://www.rarlab.com/technote.htm.
bool rar5_locked(const char *path) {
    static const unsigned char mark[8] = {'R', 'a', 'r', '!', 0x1A, 0x07, 0x01, 0x00};
    const auto number = [](const std::string &bytes, size_t &at) {
        uint64_t value = 0;
        for (int shift = 0; at < bytes.size() && shift < 63; shift += 7) {
            const unsigned char c = (unsigned char)bytes[at++];
            value |= uint64_t(c & 0x7F) << shift;
            if (!(c & 0x80)) break;
        }
        return value;
    };
    FILE *f = fopen(path, "rb");
    if (!f) return false;
    bool locked = false;
    unsigned char first[8];
    if (fread(first, 1, 8, f) == 8 && memcmp(first, mark, 8) == 0) {
        for (int block = 0; block < 100000 && !locked; block++) {
            // A checksum of four bytes, then the header's size in up to three.
            std::string start(7, 0);
            if (fread(&start[0], 1, 7, f) != 7) break;
            size_t at = 4;
            const uint64_t size = number(start, at);
            if (size < 2 || size > (2u << 20) || fseeko(f, off_t(at) - 7, SEEK_CUR) != 0) break;
            std::string head(size_t(size), 0);
            if (fread(&head[0], 1, head.size(), f) != head.size()) break;
            at = 0;
            const uint64_t type = number(head, at), flags = number(head, at);
            const uint64_t extra = flags & 1 ? number(head, at) : 0, data = flags & 2 ? number(head, at) : 0;
            if (type == 4) locked = true; // even the names are encrypted
            if (type == 5 || extra > size || data > uint64_t(INT64_MAX)) break;
            for (size_t e = head.size() - size_t(extra); type == 2 && e < head.size();) {
                const uint64_t length = number(head, e);
                if (length == 0 || length > head.size() - e) break;
                const size_t next = e + size_t(length);
                if (number(head, e) == 1) locked = true;
                e = next;
            }
            if (fseeko(f, off_t(data), SEEK_CUR) != 0) break;
        }
    }
    fclose(f);
    return locked;
}

} // namespace

struct bn_archive {
    struct archive *reader;
    std::string path;
};

// Why the last call failed: -2 it needs a password, -3 a kind of packing it does not know, -1 damage.
static int reason(bn_archive *a) {
    const Libarchive &lib = library();
    const char *why = lib.error ? lib.error(a->reader) : nullptr;
    const auto says = [why](const char *word) { return why && strcasestr(why, word); };
    if (says("encrypt") || says("password") || says("passphrase") ||
        (lib.anyEncrypted && lib.anyEncrypted(a->reader) > 0) || rar5_locked(a->path.c_str())) return -2;
    return says("unsupported") || says("unavailable") ? -3 : -1;
}

bn_archive *bn_archive_open(const char *path) {
    const Libarchive &lib = library();
    if (!lib.ready) return nullptr;
    const Utf8Names names;
    struct archive *reader = lib.make();
    if (!reader) return nullptr;
    lib.filters(reader);
    lib.formats(reader);
    if (lib.open(reader, path, 65536) != 0) {
        lib.release(reader);
        return nullptr;
    }
    return new bn_archive{reader, path};
}

void bn_archive_close(bn_archive *a) {
    if (!a) return;
    library().release(a->reader);
    delete a;
}

int bn_archive_next(bn_archive *a, const char **name, int *is_file, int *locked) {
    const Libarchive &lib = library();
    const Utf8Names names;
    struct archive_entry *entry = nullptr;
    int state;
    // -10 asks for another try; everything from -20 up (a warning) still gives a usable entry.
    int tries = 0;
    do state = lib.next(a->reader, &entry); while (state == -10 && ++tries < 100);
    if (state == 1) return 0;
    if (state < -20 || state == -10 || !entry) return reason(a);
    *name = lib.name8 ? lib.name8(entry) : nullptr;
    if (!*name) *name = lib.name(entry);
    if (!*name) *name = "";
    *is_file = (lib.kind(entry) & 0170000) == 0100000;
    *locked = lib.encrypted ? lib.encrypted(entry) > 0 : 0;
    return 1;
}

long bn_archive_read(bn_archive *a, void *buffer, size_t size) {
    const long got = long(library().read(a->reader, buffer, size));
    return got >= 0 ? got : reason(a);
}

const char *bn_archive_version(void) {
    const Libarchive &lib = library();
    return lib.ready && lib.version ? lib.version() : "";
}
