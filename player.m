// The bridge to mpv. mpv draws straight into a graphics-chip layer laid over the window, so no
// frame is ever copied through normal memory. Stremio and mpv's own Mac player do the same.
#import <AppKit/AppKit.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <OpenGL/OpenGL.h>
#import <OpenGL/gl3.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <pthread.h>

// The few parts of mpv's public interface used here (client.h, render.h, render_gl.h).
typedef struct { int type; void *data; } Param;
typedef struct { void *(*get)(void *, const char *); void *ctx; } GLInit;
typedef struct { int fbo, w, h, format; } GLTarget;
enum { API_TYPE = 1, GL_INIT = 2, GL_FBO = 3, FLIP_Y = 4, BLOCK_FOR_TIME = 12, UPDATE_FRAME = 1, F_STRING = 1, F_FLAG = 3, F_DOUBLE = 5 };
extern void *mpv_create(void); extern int mpv_initialize(void *); extern void mpv_terminate_destroy(void *); extern void mpv_free(void *);
extern int mpv_set_option_string(void *, const char *, const char *); extern int mpv_command(void *, const char **);
extern int mpv_command_async(void *, uint64_t, const char **);
extern int mpv_get_property(void *, const char *, int, void *);
extern int mpv_render_context_create(void **, void *, Param *); extern void mpv_render_context_free(void *);
extern void mpv_render_context_set_update_callback(void *, void (*)(void *), void *);
extern uint64_t mpv_render_context_update(void *); extern int mpv_render_context_render(void *, Param *); extern void mpv_render_context_report_swap(void *);

static void *mp, *rc;
static CGLPixelFormatObj pix; static CGLContextObj gl;
static dispatch_queue_t queue;
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static bool force; static uint64_t drawn; static bool snap;
static IOPMAssertionID awake;

@interface FilmLayer : CAOpenGLLayer @end
@implementation FilmLayer
- (CGLPixelFormatObj)copyCGLPixelFormatForDisplayMask:(uint32_t)m { (void)m; return CGLRetainPixelFormat(pix); }
- (CGLContextObj)copyCGLContextForPixelFormat:(CGLPixelFormatObj)p { (void)p; return CGLRetainContext(gl); }
- (BOOL)canDrawInCGLContext:(CGLContextObj)c pixelFormat:(CGLPixelFormatObj)p forLayerTime:(CFTimeInterval)t displayTime:(const CVTimeStamp *)d {
    (void)c; (void)p; (void)t; (void)d;
    pthread_mutex_lock(&mu);
    BOOL yes = rc && ((mpv_render_context_update(rc) & UPDATE_FRAME) || force);
    pthread_mutex_unlock(&mu);
    return yes;
}
- (void)drawInCGLContext:(CGLContextObj)c pixelFormat:(CGLPixelFormatObj)p forLayerTime:(CFTimeInterval)t displayTime:(const CVTimeStamp *)d {
    pthread_mutex_lock(&mu);
    if (rc) {
        force = false;
        GLint fbo = 0, box[4] = { 0 }; glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &fbo); glGetIntegerv(GL_VIEWPORT, box);
        GLTarget to = { fbo, box[2], box[3], 0 }; int flip = 1, block = 0;
        Param ps[] = { { GL_FBO, &to }, { FLIP_Y, &flip }, { BLOCK_FOR_TIME, &block }, { 0, NULL } };
        mpv_render_context_render(rc, ps);
        drawn++;
        if (snap && box[2] > 0) {   // tests only: save what was really drawn
            uint8_t *px = malloc((size_t)box[2] * box[3] * 3); glPixelStorei(GL_PACK_ALIGNMENT, 1);
            glBindFramebuffer(GL_READ_FRAMEBUFFER, (GLuint)fbo);
            glReadPixels(0, 0, box[2], box[3], GL_RGB, GL_UNSIGNED_BYTE, px);
            FILE *f = fopen([NSTemporaryDirectory() stringByAppendingPathComponent:@"flickmoth-test.ppm"].fileSystemRepresentation, "wb");
            if (f) { fprintf(f, "P6 %d %d 255\n", box[2], box[3]);
            for (int y = box[3] - 1; y >= 0; y--) fwrite(px + (size_t)y * box[2] * 3, 1, (size_t)box[2] * 3, f); fclose(f); }
            free(px); snap = false;
        }
    }
    pthread_mutex_unlock(&mu);
    [super drawInCGLContext:c pixelFormat:p forLayerTime:t displayTime:d];
    if (rc) mpv_render_context_report_swap(rc);
}
@end

@interface FilmView : NSView @end
@implementation FilmView
- (NSView *)hitTest:(NSPoint)p { (void)p; return nil; }   // clicks go to the window underneath
@end

static FilmView *view; static FilmLayer *layer;
static void redraw(void *x) { (void)x; dispatch_async(queue, ^{ [layer display]; [CATransaction flush]; }); }
static void *gl_symbol(void *x, const char *name) { (void)x; return dlsym(RTLD_DEFAULT, name); }

int32_t pl_start(uint32_t quiet) {
    NSWindow *win = NSApp.windows.firstObject;
    if (!win) { fprintf(stderr, "player: no window\n"); return 0; }
    CGLPixelFormatAttribute want[] = { kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core, kCGLPFADoubleBuffer, kCGLPFAAllowOfflineRenderers, kCGLPFASupportsAutomaticGraphicsSwitching, kCGLPFAAccelerated, 0 };
    GLint n = 0;
    if (CGLChoosePixelFormat(want, &pix, &n) != kCGLNoError || !pix) {   // no graphics chip, as in a virtual Mac: draw without one
        want[sizeof want / sizeof *want - 2] = 0;
        CGLChoosePixelFormat(want, &pix, &n);
    }
    if (!pix || CGLCreateContext(pix, NULL, &gl) != kCGLNoError) { fprintf(stderr, "player: no OpenGL\n"); return 0; }
    mp = mpv_create();
    if (!mp) return 0;
    const char *opts[][2] = { { "vo", "libmpv" }, { "hwdec", "videotoolbox" }, { "keep-open", "yes" }, { "sub-auto", "fuzzy" }, { "force-window", "no" }, { "ytdl", "no" }, { "volume-max", "200" }, { "slang", "eng,en" }, { "network-timeout", "30" },
        { "stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=5" }, { "subs-fallback", "yes" },
        { "demuxer-max-bytes", "96MiB" }, { "demuxer-max-back-bytes", "32MiB" } };
    for (size_t i = 0; i < sizeof opts / sizeof *opts; i++) mpv_set_option_string(mp, opts[i][0], opts[i][1]);
    if (quiet) mpv_set_option_string(mp, "volume", "5");
    if (mpv_initialize(mp) < 0) { fprintf(stderr, "player: mpv did not start\n"); return 0; }
    CGLSetCurrentContext(gl);
    GLInit init = { gl_symbol, NULL };
    Param ps[] = { { API_TYPE, "opengl" }, { GL_INIT, &init }, { 0, NULL } };
    int made = mpv_render_context_create(&rc, mp, ps);
    CGLSetCurrentContext(NULL);
    if (made < 0) { fprintf(stderr, "player: mpv could not draw (%d)\n", made); return 0; }
    queue = dispatch_queue_create("flickmoth.draw", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    layer = [FilmLayer new]; layer.asynchronous = NO; layer.needsDisplayOnBoundsChange = YES; layer.opaque = YES;
    layer.backgroundColor = CGColorGetConstantColor(kCGColorBlack);
    view = [[FilmView alloc] initWithFrame:NSZeroRect];
    view.layer = layer; view.wantsLayer = YES; view.hidden = YES;
    [win.contentView addSubview:view positioned:NSWindowAbove relativeTo:nil];
    mpv_render_context_set_update_callback(rc, redraw, NULL);
    return 1;
}
/// Puts the film in the window: points from the top left.
void pl_place(double w, double h, uint32_t show) {
    NSView *box = view.superview; if (!box) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    layer.contentsScale = box.window.backingScaleFactor;
    pthread_mutex_lock(&mu); force = true; pthread_mutex_unlock(&mu);
    view.frame = NSMakeRect(0, box.isFlipped ? 0 : box.bounds.size.height - h, w, h);
    view.hidden = !show;
    [CATransaction commit];
    redraw(NULL);
}
int32_t pl_load(const uint8_t *path, size_t n, double start) {
    NSString *s = [[NSString alloc] initWithBytes:path length:n encoding:NSUTF8StringEncoding]; if (!s) return 0;
    char sb[32] = "none"; if (start > 0.0) snprintf(sb, sizeof sb, "%.3f", start);   // even "0" costs a slow jump
    const char *cs[] = { "set", "start", sb, NULL }; mpv_command_async(mp, 0, cs);
    const char *c[] = { "loadfile", s.UTF8String, NULL }; int ok = mpv_command_async(mp, 0, c) >= 0; [s release]; return ok;
}
// Blood has no way to take a dropped file yet, so the window's own view is taught to.
static char dropped[4096];
static NSString *dragged(id<NSDraggingInfo> info) {
    NSURL *u = [[info.draggingPasteboard readObjectsForClasses:@[NSURL.class] options:@{ NSPasteboardURLReadingFileURLsOnlyKey: @YES }] firstObject];
    BOOL folder = YES; return u && [NSFileManager.defaultManager fileExistsAtPath:u.path isDirectory:&folder] && !folder ? u.path : nil;
}
@interface DropView : NSView @end      // adds nothing but these, so a plain view can become one
@implementation DropView
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info { return dragged(info) ? NSDragOperationCopy : NSDragOperationNone; }
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info { return [self draggingEntered:info]; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info { NSString *f = dragged(info); return f && strlcpy(dropped, f.UTF8String, sizeof dropped) < sizeof dropped; }
@end
void pl_take_drops(void) {
    NSView *v = NSApp.windows.firstObject.contentView;
    if (object_getClass(v) != NSView.class) return;
    object_setClass(v, DropView.class);
    [v registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
}
/// The path of a film dropped on the window since last time; answers its length.
uint64_t pl_dropped(uint8_t *out, size_t n) { size_t len = strlen(dropped); if (!len || len > n) return 0; memcpy(out, dropped, len); dropped[0] = 0; return len; }
/// A flickmoth:// install link on a website; macOS hands it over here.
static char linked[8192];
@interface Links : NSObject @end
@implementation Links
+ (void)open:(NSAppleEventDescriptor *)e reply:(NSAppleEventDescriptor *)r {
    (void)r; NSString *s = [e paramDescriptorForKeyword:keyDirectObject].stringValue;
    if (s && strlcpy(linked, s.UTF8String, sizeof linked) >= sizeof linked) linked[0] = 0;
    [NSApp activateIgnoringOtherApps:YES];
}
@end
void pl_take_links(void) {
    [NSAppleEventManager.sharedAppleEventManager setEventHandler:Links.class andSelector:@selector(open:reply:) forEventClass:kInternetEventClass andEventID:kAEGetURL];
}
uint64_t pl_link(uint8_t *out, size_t n) { size_t len = strlen(linked); if (!len || len > n) return 0; memcpy(out, linked, len); linked[0] = 0; return len; }
/// Tests only: goes through the same steps as letting go of a file over the window.
@interface FakeDrag : NSObject @property (retain) NSPasteboard *draggingPasteboard; @end
@implementation FakeDrag @synthesize draggingPasteboard; @end
void pl_test_drop(const uint8_t *path, size_t len) {
    NSString *f = [[[NSString alloc] initWithBytes:path length:len encoding:NSUTF8StringEncoding] autorelease];
    FakeDrag *d = [[[FakeDrag alloc] init] autorelease]; d.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
    [d.draggingPasteboard writeObjects:@[[NSURL fileURLWithPath:f]]];
    NSView<NSDraggingDestination> *v = (id)NSApp.windows.firstObject.contentView;
    if ([v draggingEntered:(id)d] == NSDragOperationCopy) [v performDragOperation:(id)d];
    [d.draggingPasteboard releaseGlobally];
}

/// Asks for a film with the normal Mac open window; answers how many bytes of path it wrote.
uint64_t pl_pick(uint8_t *out, size_t n) {
    NSOpenPanel *p = [NSOpenPanel openPanel]; p.message = @"Choose a film to play"; p.allowsMultipleSelection = NO;
    if ([p runModal] != NSModalResponseOK) return 0;
    const char *s = p.URL.path.UTF8String; size_t len = strlen(s); if (len > n) return 0;
    memcpy(out, s, len); return len;
}
static const char *one_line(char *s) { if (!s) return ""; for (char *c = s; *c; c++) if (*c == '\t' || *c == '\n' || *c == '\r') *c = ' '; return s; }
/// Writes one track per line as type, id, lang, title, external, selected (tabs between).
/// A line that would not fit is left out whole, never cut in half.
uint64_t pl_tracks(uint8_t *out, size_t n) {
    if (!mp) return 0;
    int64_t count = 0;
    if (mpv_get_property(mp, "track-list/count", 4, &count) < 0 || count < 0) count = 0;
    size_t used = 0;
    for (int64_t i = 0; i < count; i++) {
        char key[64];
        char *type = NULL, *lang = NULL, *title = NULL; int64_t id = 0; int ext = 0, sel = 0;
        snprintf(key, sizeof key, "track-list/%lld/type", (long long)i); mpv_get_property(mp, key, F_STRING, &type);
        snprintf(key, sizeof key, "track-list/%lld/id", (long long)i); mpv_get_property(mp, key, 4, &id);
        snprintf(key, sizeof key, "track-list/%lld/lang", (long long)i); mpv_get_property(mp, key, F_STRING, &lang);
        snprintf(key, sizeof key, "track-list/%lld/title", (long long)i); mpv_get_property(mp, key, F_STRING, &title);
        snprintf(key, sizeof key, "track-list/%lld/external", (long long)i); mpv_get_property(mp, key, F_FLAG, &ext);
        snprintf(key, sizeof key, "track-list/%lld/selected", (long long)i); mpv_get_property(mp, key, F_FLAG, &sel);
        char line[1024];
        int len = snprintf(line, sizeof line, "%s\t%lld\t%s\t%s\t%d\t%d\n", type ? type : "", (long long)id, one_line(lang), one_line(title), ext, sel);
        if (len > 0 && (size_t)len < sizeof line && used + len <= n) { memcpy(out + used, line, len); used += len; }
        mpv_free(type); mpv_free(lang); mpv_free(title);
    }
    return used;
}
uint64_t pl_track_count(void) {
    int64_t count = 0;
    if (!mp || mpv_get_property(mp, "track-list/count", 4, &count) < 0 || count < 0) return 0;
    return (uint64_t)count;
}
/// Whether the loaded film is this one. The path is never printed or stored.
uint32_t pl_loaded(const uint8_t *path, size_t n) {
    char *cur = NULL;
    if (!mp || mpv_get_property(mp, "path", F_STRING, &cur) < 0 || !cur) { if (cur) mpv_free(cur); return 0; }
    uint32_t same = strlen(cur) == n && memcmp(cur, path, n) == 0;
    mpv_free(cur);
    return same;
}
void pl_awake(uint32_t);
void pl_pause(void) { const char *c[] = { "cycle", "pause", NULL }; mpv_command_async(mp, 0, c); }
/// Jumps on the seek bar land on the nearest quick point: finding the exact frame of a 4K web film takes seconds.
void pl_seek(double to, uint32_t absolute) { char s[32]; snprintf(s, sizeof s, "%.2f", to); const char *c[] = { "seek", s, absolute ? "absolute+keyframes" : "relative+exact", NULL }; mpv_command_async(mp, 0, c); }
void pl_volume(double by) { char s[32]; snprintf(s, sizeof s, "%.0f", by); const char *c[] = { "add", "volume", s, NULL }; mpv_command_async(mp, 0, c); }
/// Sets a player property without waiting for mpv.
void pl_set(const uint8_t *name, size_t nn, const uint8_t *value, size_t vn) {
    NSString *k = [[NSString alloc] initWithBytes:name length:nn encoding:NSUTF8StringEncoding];
    NSString *v = [[NSString alloc] initWithBytes:value length:vn encoding:NSUTF8StringEncoding];
    if (!k || !v) { [k release]; [v release]; return; }
    const char *c[] = { "set", k.UTF8String, v.UTF8String, NULL }; mpv_command_async(mp, 0, c); [k release]; [v release];
}
/// Shows or hides subtitles. The track stays loaded: switching one off and on makes mpv drop
/// everything it has buffered and download the film again.
void pl_subtitles(void) {
    int64_t id = 0;
    if (mpv_get_property(mp, "current-tracks/sub/id", 4, &id) < 0) { const char *c[] = { "set", "sid", "auto", NULL }; mpv_command_async(mp, 0, c); return; }
    const char *c[] = { "cycle", "sub-visibility", NULL }; mpv_command_async(mp, 0, c);
}
/// Tests only: measures how loud the film's sound is.
void pl_meter(void) { const char *c[] = { "af", "add", "@meter:lavfi=[astats=metadata=1:reset=20]", NULL }; mpv_command_async(mp, 0, c); }
/// Stops the film and empties the player.
void pl_stop(void) { if (!mp) return; const char *c[] = { "stop", NULL }; mpv_command_async(mp, 0, c); pl_awake(0); }
/// Adds one request header for the next film ("Name: value"); an empty one clears them all.
void pl_header(const uint8_t *line, size_t n) {
    NSString *s = [[NSString alloc] initWithBytes:line length:n encoding:NSUTF8StringEncoding]; if (!s) return;
    const char *c[] = { "change-list", "http-header-fields", n ? "append" : "clr", s.UTF8String, NULL }; mpv_command_async(mp, 0, c); [s release];
}
/// Offers a subtitle file from a web link, switching to it.
void pl_add_subtitle(const uint8_t *url, size_t n, const uint8_t *title, size_t tn, const uint8_t *lang, size_t ln) {
    NSString *s = [[NSString alloc] initWithBytes:url length:n encoding:NSUTF8StringEncoding];
    NSString *t = [[NSString alloc] initWithBytes:title length:tn encoding:NSUTF8StringEncoding];
    NSString *l = [[NSString alloc] initWithBytes:lang length:ln encoding:NSUTF8StringEncoding];
    if (!s) { [t release]; [l release]; return; }
    const char *c[] = { "sub-add", s.UTF8String, "select", t ? t.UTF8String : "Plugin", l ? l.UTF8String : "", NULL };
    mpv_command_async(mp, 0, c); [s release]; [t release]; [l release];
}
static uint32_t flag(const char *k) { int f = 0; if (mp) mpv_get_property(mp, k, F_FLAG, &f); return (uint32_t)f; }
/// Volume in percent; 0 while muted. Above 100 boosts quiet films.
double pl_loudness(void) { if (!mp || flag("mute")) return 0; double d = 0; mpv_get_property(mp, "volume", F_DOUBLE, &d); return d; }
void pl_mute(void) { const char *c[] = { "cycle", "mute", NULL }; mpv_command_async(mp, 0, c); }
/// 1 once there is a picture to show.
uint32_t pl_showing(void) { return flag("vo-configured"); }
/// 1 when the film reached its end (keep-open keeps the last frame).
uint32_t pl_eof(void) { return flag("eof-reached"); }
/// 1 while the film is stopped to load more.
uint32_t pl_waiting(void) { return flag("seeking") || flag("paused-for-cache"); }
/// 1 when the player has nothing to play: not started, or the film failed.
uint32_t pl_idle(void) { return flag("idle-active"); }
/// Opens a web page in the normal browser.
void pl_browse(const uint8_t *url, size_t n) {
    NSString *s = [[NSString alloc] initWithBytes:url length:n encoding:NSUTF8StringEncoding]; NSURL *u = s ? [NSURL URLWithString:s] : nil;
    if (u && [u.scheme isEqualToString:@"https"]) [[NSWorkspace sharedWorkspace] openURL:u];
    [s release];
}
static double num(const char *k) { double d = 0; mpv_get_property(mp, k, F_DOUBLE, &d); return d; }
double pl_time(void) { return num("time-pos"); }
double pl_length(void) { return num("duration"); }
uint32_t pl_paused(void) { int f = 1; mpv_get_property(mp, "pause", F_FLAG, &f); return (uint32_t)f; }
/// Keeps the screen on while a film plays.
void pl_awake(uint32_t on) {
    if (on && !awake) IOPMAssertionCreateWithName(kIOPMAssertionTypeNoDisplaySleep, kIOPMAssertionLevelOn, CFSTR("Playing a film"), &awake);
    if (!on && awake) { IOPMAssertionRelease(awake); awake = 0; }
}
void pl_snap(void) { snap = true; pthread_mutex_lock(&mu); force = true; pthread_mutex_unlock(&mu); redraw(NULL); }
void pl_report(void) {
    char *hw = NULL, *ao = NULL, *sub = NULL, *sid = NULL; mpv_get_property(mp, "sid", F_STRING, &sid); mpv_get_property(mp, "hwdec-current", F_STRING, &hw); mpv_get_property(mp, "current-ao", F_STRING, &ao); mpv_get_property(mp, "sub-text", F_STRING, &sub);
    fprintf(stderr, "at %.2f of %.2f, drawn %llu, dropped %.0f, late %.0f, chip %s, sound %s, av-gap %.3f, film %.0fx%.0f in %.0fx%.0f, subtitle %s shown %u [%s], paused %u, fullscreen %d, covered %d\n", pl_time(), pl_length(), (unsigned long long)drawn,
        num("frame-drop-count") + num("decoder-frame-drop-count"), num("vo-delayed-frame-count"), hw ? hw : "-", ao ? ao : "-", num("avsync"), num("width"), num("height"),
        view.frame.size.width, view.frame.size.height, sid ? sid : "-", flag("sub-visibility"), sub ? sub : "", pl_paused(), (view.window.styleMask & NSWindowStyleMaskFullScreen) != 0, !(view.window.occlusionState & NSWindowOcclusionStateVisible));
    fprintf(stderr, "   waiting %u, seeking %u, buffered %.1f s, speed %.1f MB/s, film rate %.1f MB/s\n", flag("paused-for-cache"), flag("seeking"), num("demuxer-cache-duration"), num("cache-speed") / 1e6, num("video-bitrate") / 8e6);
    char *ac = NULL, *lvl = NULL, *dev = NULL, *op = NULL; mpv_get_property(mp, "audio-codec-name", F_STRING, &ac); mpv_get_property(mp, "af-metadata/meter/lavfi.astats.Overall.RMS_level", F_STRING, &lvl);
    mpv_get_property(mp, "audio-device", F_STRING, &dev); mpv_get_property(mp, "audio-out-params", F_STRING, &op);
    fprintf(stderr, "   sound: codec %s, level %s dB, volume %.0f, muted %u, device %s, sent as %s\n", ac ? ac : "-", lvl ? lvl : "-", num("volume"), flag("mute"), dev ? dev : "-", op ? op : "-");
    mpv_free(ac); mpv_free(lvl); mpv_free(dev); mpv_free(op);
    char *aid = NULL, *sl = NULL, *st = NULL, *al = NULL, *at = NULL;
    mpv_get_property(mp, "aid", F_STRING, &aid);
    mpv_get_property(mp, "current-tracks/sub/lang", F_STRING, &sl); mpv_get_property(mp, "current-tracks/sub/title", F_STRING, &st);
    mpv_get_property(mp, "current-tracks/audio/lang", F_STRING, &al); mpv_get_property(mp, "current-tracks/audio/title", F_STRING, &at);
    fprintf(stderr, "   chosen: sub lang %s title [%s], sound aid %s lang %s title [%s], sub-delay %.1f, sub-scale %.2f, sub-pos %.0f\n",
        sl ? sl : "-", st ? st : "", aid ? aid : "-", al ? al : "-", at ? at : "", num("sub-delay"), num("sub-scale"), num("sub-pos"));
    mpv_free(aid); mpv_free(sl); mpv_free(st); mpv_free(al); mpv_free(at);
    mpv_free(hw); mpv_free(ao); mpv_free(sub); mpv_free(sid);
}
void pl_close(void) {
    if (!mp) return;
    pl_awake(0);
    mpv_render_context_set_update_callback(rc, NULL, NULL);
    dispatch_sync(queue, ^{});
    [view removeFromSuperview];
    CGLSetCurrentContext(gl);
    pthread_mutex_lock(&mu); void *old = rc; rc = NULL; mpv_render_context_free(old); pthread_mutex_unlock(&mu);
    mpv_terminate_destroy(mp); mp = NULL;
}
