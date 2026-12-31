// Downloads in the background: text answers from plugins, and posters shrunk to size.
// The window asks with pl_get / pl_poster and collects finished ones with pl_done + pl_take.
#include <time.h>
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#include <pthread.h>

enum { MOST_TEXT = 16 << 20, MOST_WAITING = 1024 };
typedef struct { uint64_t id, status, w, h, len; uint8_t *bytes; } Done;
static Done done[MOST_WAITING]; static int first, count;
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER; static uint64_t last_id;

static void finish(Done d) {
    pthread_mutex_lock(&mu);
    if (count < MOST_WAITING) { done[(first + count) % MOST_WAITING] = d; count++; } else free(d.bytes);
    pthread_mutex_unlock(&mu);
}
static NSURLSession *session(bool posters) {
    static NSURLSession *text, *pics; static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Plugin links can hold private keys, so their traffic is never written to disk. Posters are.
        NSURLSessionConfiguration *a = [NSURLSessionConfiguration ephemeralSessionConfiguration]; a.timeoutIntervalForRequest = 25;
        text = [[NSURLSession sessionWithConfiguration:a] retain];
        NSURLSessionConfiguration *b = [NSURLSessionConfiguration defaultSessionConfiguration]; b.timeoutIntervalForRequest = 20; b.HTTPMaximumConnectionsPerHost = 8;
        b.requestCachePolicy = NSURLRequestReturnCacheDataElseLoad; b.HTTPShouldSetCookies = NO;
        b.URLCache = [[[NSURLCache alloc] initWithMemoryCapacity:4 << 20 diskCapacity:200 << 20 directoryURL:nil] autorelease];
        pics = [[NSURLSession sessionWithConfiguration:b] retain];
    });
    return posters ? pics : text;
}
/// Posters fill their frame; a see-through picture gets a dark back, unless `clear` keeps it see-through.
static bool shrink(NSData *data, int w, int h, bool clear, uint8_t *out) {
    CGImageSourceRef src = CGImageSourceCreateWithData((CFDataRef)data, NULL); if (!src) return false;
    NSDictionary *o = @{ (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @(MAX(w, h) * 3 / 2), (id)kCGImageSourceCreateThumbnailWithTransform: @YES };
    CGImageRef im = CGImageSourceCreateThumbnailAtIndex(src, 0, (CFDictionaryRef)o); CFRelease(src); if (!im) return false;
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(out, (size_t)w, (size_t)h, 8, (size_t)w * 4, rgb, kCGImageAlphaPremultipliedLast); CGColorSpaceRelease(rgb);
    if (!c) { CGImageRelease(im); return false; }
    if (clear) CGContextClearRect(c, CGRectMake(0, 0, w, h)); else { CGContextSetRGBFillColor(c, 0.14, 0.14, 0.16, 1); CGContextFillRect(c, CGRectMake(0, 0, w, h)); }
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    CGFloat k = MAX(w / (CGFloat)CGImageGetWidth(im), h / (CGFloat)CGImageGetHeight(im)), iw = CGImageGetWidth(im) * k, ih = CGImageGetHeight(im) * k;
    CGContextDrawImage(c, CGRectMake((w - iw) / 2, (h - ih) / 2, iw, ih), im);
    // Blood wants the colours as they are, not already darkened by how see-through they are.
    if (clear) for (int i = 0; i < w * h * 4; i += 4) if (out[i + 3]) for (int k = 0; k < 3; k++) out[i + k] = (uint8_t)MIN(255, out[i + k] * 255 / out[i + 3]);
    CGContextRelease(c); CGImageRelease(im); return true;
}
static uint64_t fetch(const uint8_t *url, size_t n, int w, int h) {
    uint64_t me = ++last_id;
    NSString *s = [[[NSString alloc] initWithBytes:url length:n encoding:NSUTF8StringEncoding] autorelease];
    NSURL *u = s ? [NSURL URLWithString:s] : nil;
    if ([u.scheme isEqualToString:@"flickmoth"]) {   // our own logo, from inside the app
        NSData *own = [NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"logo" ofType:@"png"]]; Done d = { .id = me };
        d.bytes = malloc((size_t)w * h * 4);
        if (own && shrink(own, w, h, true, d.bytes)) { d.status = 200; d.w = (uint64_t)w; d.h = (uint64_t)h; d.len = (uint64_t)w * h * 4; } else { free(d.bytes); d.bytes = NULL; }
        finish(d); return me;
    }
    if (!u || !([u.scheme isEqualToString:@"https"] || [u.scheme isEqualToString:@"http"])) { finish((Done){ .id = me }); return me; }
    [[session(w > 0) dataTaskWithURL:u completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
        Done d = { .id = me };
        if (!e && [r isKindOfClass:[NSHTTPURLResponse class]]) d.status = (uint64_t)((NSHTTPURLResponse *)r).statusCode;
        if (d.status == 200 && w > 0) {
            d.bytes = malloc((size_t)w * h * 4);
            if (shrink(data, w, h, false, d.bytes)) { d.w = (uint64_t)w; d.h = (uint64_t)h; d.len = (uint64_t)w * h * 4; } else { free(d.bytes); d.bytes = NULL; d.status = 0; }
        } else if (d.status == 200 && data.length <= MOST_TEXT) {
            d.len = data.length; d.bytes = malloc(d.len + 1); memcpy(d.bytes, data.bytes, d.len);
        } else if (d.status == 200) d.status = 0;
        finish(d);
    }] resume];
    return me;
}
uint64_t pl_get(const uint8_t *url, size_t n) { return fetch(url, n, 0, 0); }
uint64_t pl_poster(const uint8_t *url, size_t n, uint32_t w, uint32_t h) { return fetch(url, n, (int)w, (int)h); }
/// Describes the oldest finished download as [id, status, w, h, bytes]; 0 when there is none.
uint32_t pl_done(uint64_t *out, size_t n) {
    pthread_mutex_lock(&mu); uint32_t any = count > 0 && n >= 5;
    if (any) { Done *d = &done[first]; out[0] = d->id; out[1] = d->status; out[2] = d->w; out[3] = d->h; out[4] = d->len; }
    pthread_mutex_unlock(&mu); return any;
}
/// Copies that download out and forgets it.
void pl_take(uint8_t *out, size_t n) {
    pthread_mutex_lock(&mu);
    if (count > 0) { Done *d = &done[first]; if (d->bytes) { memcpy(out, d->bytes, MIN(n, d->len)); free(d->bytes); } first = (first + 1) % MOST_WAITING; count--; }
    pthread_mutex_unlock(&mu);
}

// IMDb publishes every rating once a day, free and without a key. We keep the ones with 100 votes or
// more as one sorted list on disk ([title number, rating x 10]) and look titles up in it.
static uint64_t *rates; static size_t rated; static NSData *rates_file;
static int by_number(const void *a, const void *b) { uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b; return x < y ? -1 : x > y; }
static void open_ratings(NSString *path) {
    NSData *d = [[NSData alloc] initWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL]; if (d.length < 8) { [d release]; return; }
    pthread_mutex_lock(&mu); [rates_file release]; rates_file = d; rates = (uint64_t *)d.bytes; rated = d.length / 8; pthread_mutex_unlock(&mu);
}
static NSData *pack_ratings(NSData *gz) {
    const uint8_t *b = gz.bytes; if (gz.length < 20 || b[0] != 0x1f || b[1] != 0x8b) return nil;
    size_t at = 10; if (b[3] & 8) { while (at < gz.length && b[at]) at++; at++; }   // skip the gzip label and file name
    if (at + 8 >= gz.length) return nil;
    NSData *text = [[gz subdataWithRange:NSMakeRange(at, gz.length - at - 8)] decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
    NSMutableData *out = [NSMutableData data]; const char *c = text.bytes, *end = c + text.length;
    while (c < end) {
        const char *stop = memchr(c, '\n', (size_t)(end - c)); if (!stop) break;
        char line[64]; size_t len = MIN((size_t)(stop - c), sizeof line - 1); memcpy(line, c, len); line[len] = 0; c = stop + 1;
        unsigned id, whole, tenth, votes;
        if (sscanf(line, "tt%u\t%u.%u\t%u", &id, &whole, &tenth, &votes) == 4 && votes >= 100) { uint64_t v = (uint64_t)id << 8 | (whole * 10 + tenth); [out appendBytes:&v length:8]; }
    }
    qsort(out.mutableBytes, out.length / 8, 8, by_number);
    return out.length > 80000 ? out : nil;   // anything smaller is not the real file
}
/// Opens the saved ratings, and fetches new ones when they are a week old.
void pl_ratings(const uint8_t *path, size_t len) {
    NSString *file = [[NSString alloc] initWithBytes:path length:len encoding:NSUTF8StringEncoding]; if (!file) return;
    open_ratings(file);
    NSDate *made = [NSFileManager.defaultManager attributesOfItemAtPath:file error:NULL].fileModificationDate;
    if (made && -made.timeIntervalSinceNow < 7 * 86400) { [file release]; return; }
    [[session(false) dataTaskWithURL:[NSURL URLWithString:@"https://datasets.imdbws.com/title.ratings.tsv.gz"] completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
        NSData *packed = e ? nil : pack_ratings(data);
        if (packed && [packed writeToFile:file atomically:YES]) open_ratings(file);
        [file release];
    }] resume];
}
uint64_t pl_rated(void) { pthread_mutex_lock(&mu); uint64_t n = rated; pthread_mutex_unlock(&mu); return n; }
/// A title's IMDb rating times ten; 0 when it has none.
uint32_t pl_rating(uint64_t id) {
    pthread_mutex_lock(&mu); size_t lo = 0, hi = rated;
    while (lo < hi) { size_t mid = (lo + hi) / 2; if (rates[mid] >> 8 < id) lo = mid + 1; else hi = mid; }
    uint32_t found = lo < rated && rates[lo] >> 8 == id ? (uint32_t)(rates[lo] & 255) : 0;
    pthread_mutex_unlock(&mu); return found;
}
/// Seconds since 1970 on this Mac's own clock face, so days change at local midnight.
uint64_t pl_now(void) { time_t t = time(NULL); struct tm here; localtime_r(&t, &here); return (uint64_t)(t + here.tm_gmtoff); }
