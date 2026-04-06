// MiniApp — minimal Mac desktop application
// Build:  make
// Usage:  ./MiniApp [-g WxH]
// Env:    STARTUP=<unix-epoch-float>   BENCHMARK=quit

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#include <time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// ─────────────────────────────────────────────────────────────────────────────
// Global state — set before any ObjC machinery starts
// ─────────────────────────────────────────────────────────────────────────────

static struct timespec gMainStartTime;
static double          gStartupEnvTime = 0.0;   // STARTUP env var (0 = unset)
static BOOL            gBenchmarkQuit  = NO;    // YES when BENCHMARK=quit
static NSInteger       gWindowWidth    = 816;
static NSInteger       gWindowHeight   = 1056;

// ─────────────────────────────────────────────────────────────────────────────
// Time helpers
// ─────────────────────────────────────────────────────────────────────────────

static struct timespec ts_now(void) {
    struct timespec t;
    clock_gettime(CLOCK_REALTIME, &t);
    return t;
}

static double ts_sec(struct timespec t) {
    return (double)t.tv_sec + (double)t.tv_nsec * 1e-9;
}

static NSString *ts_iso(struct timespec t) {
    struct tm u;
    gmtime_r(&t.tv_sec, &u);
    char b[32];
    strftime(b, sizeof b, "%Y-%m-%dT%H:%M:%S", &u);
    return [NSString stringWithFormat:@"%s.%03ldZ", b, t.tv_nsec / 1000000L];
}

static NSString *dbl_iso(double s) {
    struct timespec t;
    t.tv_sec  = (time_t)s;
    t.tv_nsec = (long)((s - (double)t.tv_sec) * 1e9);
    if (t.tv_nsec < 0) { t.tv_nsec += 1000000000L; t.tv_sec--; }
    return ts_iso(t);
}

// ─────────────────────────────────────────────────────────────────────────────
// WindowState — per-window data
// ─────────────────────────────────────────────────────────────────────────────

@interface WindowState : NSObject
@property (nonatomic, assign) BOOL            focused;
@property (nonatomic, assign) NSSize          size;
@property (nonatomic, assign) struct timespec firstDrawTime;
@property (nonatomic, assign) BOOL            hasDrawn;
@end

@implementation WindowState
- (instancetype)init {
    if ((self = [super init])) {
        _focused  = NO;
        _size     = NSZeroSize;
        _hasDrawn = NO;
        memset(&_firstDrawTime, 0, sizeof _firstDrawTime);
    }
    return self;
}
@end

// ─────────────────────────────────────────────────────────────────────────────
// AppState — application-wide data
// ─────────────────────────────────────────────────────────────────────────────

@interface AppState : NSObject
@property (nonatomic, assign) struct timespec               startupTime;
@property (nonatomic, strong) NSMutableArray<WindowState *> *windows;
@end

@implementation AppState
- (instancetype)init {
    if ((self = [super init])) { _windows = [NSMutableArray array]; }
    return self;
}
@end

static AppState *gApp = nil;

// ─────────────────────────────────────────────────────────────────────────────
// CanvasView — NSView with an NSBitmapImageRep backing store
// ─────────────────────────────────────────────────────────────────────────────

@interface CanvasView : NSView {
    NSTrackingArea *_tracking;
}
@property (nonatomic, strong) NSBitmapImageRep *bitmap;
@property (nonatomic, strong) WindowState      *winState;
@property (nonatomic, copy)   NSString         *fixedText;    // nil → computed
@property (nonatomic, assign) BOOL              benchmarkTarget;
@property (nonatomic, assign) BOOL              benchmarkDone;

- (instancetype)initWithFrame:(NSRect)f
                     winState:(WindowState *)ws
                    fixedText:(nullable NSString *)ft;
// Render content into bitmap; caller must call setNeedsDisplay: afterward.
- (void)rebuild;
@end

@implementation CanvasView

- (instancetype)initWithFrame:(NSRect)f
                     winState:(WindowState *)ws
                    fixedText:(nullable NSString *)ft {
    if ((self = [super initWithFrame:f])) {
        _winState        = ws;
        _fixedText       = [ft copy];
        _benchmarkTarget = (ft == nil);  // only main windows are benchmark targets
        _benchmarkDone   = NO;
    }
    return self;
}

// ── bitmap ───────────────────────────────────────────────────────────────────

- (void)recreateBitmap {
    NSSize s = self.bounds.size;
    if (s.width  < 1) s.width  = 1;
    if (s.height < 1) s.height = 1;
    _bitmap = [[NSBitmapImageRep alloc]
               initWithBitmapDataPlanes:NULL
                             pixelsWide:(NSInteger)s.width
                             pixelsHigh:(NSInteger)s.height
                          bitsPerSample:8
                        samplesPerPixel:4
                               hasAlpha:YES
                               isPlanar:NO
                         colorSpaceName:NSCalibratedRGBColorSpace
                            bytesPerRow:0
                           bitsPerPixel:0];
}

- (NSFont *)textFont {
    NSFont *f = [NSFont fontWithName:@"Menlo" size:16.0];
    if (!f) f = [NSFont fontWithName:@"Courier" size:16.0];
    if (!f) f = [NSFont systemFontOfSize:16.0];
    return f;
}

// Lines to display on the canvas (and to stdout when STARTUP is active).
- (NSArray<NSString *> *)computeLines {
    if (_fixedText) return @[_fixedText];
    if (gStartupEnvTime > 0.0) {
        struct timespec rts = _winState.hasDrawn ? _winState.firstDrawTime : ts_now();
        return @[
            dbl_iso(gStartupEnvTime),
            [NSString stringWithFormat:@"%@ (+%.6f s)",
                ts_iso(gApp.startupTime),
                ts_sec(gApp.startupTime) - gStartupEnvTime],
            [NSString stringWithFormat:@"%@ (+%.6f s)",
                ts_iso(rts),
                ts_sec(rts) - gStartupEnvTime],
        ];
    }
    return @[@"This is the minimal Mac app."];
}

// Draw content into _bitmap.  Records firstDrawTime on the first call.
- (void)rebuild {
    if (!_bitmap) [self recreateBitmap];

    // Record render time before computing lines so line 3 reflects this draw.
    BOOL first = (_winState && !_winState.hasDrawn);
    if (first) {
        _winState.firstDrawTime = ts_now();
        _winState.hasDrawn      = YES;
    }

    NSArray<NSString *> *lines = [self computeLines];
    NSDictionary *attrs = @{
        NSFontAttributeName:            [self textFont],
        NSForegroundColorAttributeName: [NSColor blackColor],
    };

    const CGFloat kGap = 6.0;
    CGFloat totalH = 0.0;
    NSMutableArray<NSValue *> *szArr = [NSMutableArray arrayWithCapacity:lines.count];
    for (NSString *l in lines) {
        NSSize s = [l sizeWithAttributes:attrs];
        [szArr addObject:[NSValue valueWithSize:s]];
        totalH += s.height;
    }
    if (lines.count > 1) totalH += kGap * (CGFloat)(lines.count - 1);

    CGFloat bw = (CGFloat)_bitmap.pixelsWide;
    CGFloat bh = (CGFloat)_bitmap.pixelsHigh;

    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:
        [NSGraphicsContext graphicsContextWithBitmapImageRep:_bitmap]];

    [[NSColor whiteColor] setFill];
    NSRectFill(NSMakeRect(0, 0, bw, bh));

    // Cocoa bitmaps use a bottom-left origin (y increases upward).
    // topY = y-coordinate of the top edge of the text block.
    CGFloat topY = (bh + totalH) / 2.0;
    CGFloat curY = topY;
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSSize s = [szArr[i] sizeValue];
        curY -= s.height;
        CGFloat x = (bw - s.width) / 2.0;
        [lines[i] drawAtPoint:NSMakePoint(x, curY) withAttributes:attrs];
        if (i + 1 < lines.count) curY -= kGap;
    }

    [NSGraphicsContext restoreGraphicsState];

    // On first draw with STARTUP set, echo the three lines to stdout.
    if (first && gStartupEnvTime > 0.0) {
        for (NSString *l in lines) printf("%s\n", [l UTF8String]);
        fflush(stdout);
    }
}

// ── drawing ──────────────────────────────────────────────────────────────────

- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    if (!_bitmap) {
        [self recreateBitmap];
        [self rebuild];
    }

    [_bitmap drawInRect:self.bounds
               fromRect:NSZeroRect
              operation:NSCompositingOperationCopy
               fraction:1.0
         respectFlipped:YES
                  hints:nil];

    // Benchmark: after compositing the first frame, schedule quit.
    if (gBenchmarkQuit && _benchmarkTarget && _winState.hasDrawn && !_benchmarkDone) {
        _benchmarkDone = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            struct timespec et = ts_now();
            printf("Exit: %s\n", [ts_iso(et) UTF8String]);
            fflush(stdout);
            [NSApp terminate:nil];
        });
    }
}

- (void)setFrameSize:(NSSize)sz {
    [super setFrameSize:sz];
    if (_winState) _winState.size = sz;
    [self recreateBitmap];
    [self rebuild];
    [self setNeedsDisplay:YES];
    [self refreshTracking];
}

// ── tracking area ────────────────────────────────────────────────────────────

- (void)refreshTracking {
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc]
                 initWithRect:self.bounds
                       options:(NSTrackingMouseMoved |
                                NSTrackingMouseEnteredAndExited |
                                NSTrackingActiveInKeyWindow)
                         owner:self
                      userInfo:nil];
    [self addTrackingArea:_tracking];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    [self refreshTracking];
}

// ── first responder ───────────────────────────────────────────────────────────

- (BOOL)acceptsFirstResponder { return YES; }

// ── keyboard ─────────────────────────────────────────────────────────────────

static NSString *modsStr(NSEventModifierFlags f) {
    NSMutableArray *a = [NSMutableArray array];
    if (f & NSEventModifierFlagCommand)  [a addObject:@"Cmd"];
    if (f & NSEventModifierFlagShift)    [a addObject:@"Shift"];
    if (f & NSEventModifierFlagOption)   [a addObject:@"Opt"];
    if (f & NSEventModifierFlagControl)  [a addObject:@"Ctrl"];
    if (f & NSEventModifierFlagFunction) [a addObject:@"Fn"];
    return a.count ? [a componentsJoinedByString:@"+"] : @"none";
}

- (void)keyDown:(NSEvent *)e {
    printf("KeyDown:  keyCode=%3d  char='%s'  mods=%s\n",
           e.keyCode,
           [e.characters UTF8String] ?: "",
           [modsStr(e.modifierFlags) UTF8String]);
    [super keyDown:e];   // propagate so menu key-equivalents still fire
}

- (void)keyUp:(NSEvent *)e {
    printf("KeyUp:    keyCode=%3d  char='%s'  mods=%s\n",
           e.keyCode,
           [e.characters UTF8String] ?: "",
           [modsStr(e.modifierFlags) UTF8String]);
}

- (void)flagsChanged:(NSEvent *)e {
    printf("Flags:    mods=%s\n", [modsStr(e.modifierFlags) UTF8String]);
}

// ── mouse ─────────────────────────────────────────────────────────────────────

- (NSPoint)viewPt:(NSEvent *)e {
    return [self convertPoint:e.locationInWindow fromView:nil];
}

- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self viewPt:e];
    printf("MouseDown:    btn=0  pos=(%.1f,%.1f)  clicks=%ld\n",
           p.x, p.y, (long)e.clickCount);
}
- (void)mouseUp:(NSEvent *)e {
    NSPoint p = [self viewPt:e];
    printf("MouseUp:      btn=0  pos=(%.1f,%.1f)  clicks=%ld\n",
           p.x, p.y, (long)e.clickCount);
}
- (void)mouseDragged:(NSEvent *)e {
    NSPoint p = [self viewPt:e];
    printf("MouseDragged: btn=0  pos=(%.1f,%.1f)\n", p.x, p.y);
}
- (void)mouseMoved:(NSEvent *)e {
    NSPoint p = [self viewPt:e];
    printf("MouseMoved:         pos=(%.1f,%.1f)\n", p.x, p.y);
}
- (void)mouseEntered:(NSEvent *)e {
    (void)e;
    printf("MouseEntered\n");
}
- (void)mouseExited:(NSEvent *)e {
    (void)e;
    printf("MouseExited\n");
}

- (void)rightMouseDown:(NSEvent *)e {
    NSPoint p = [self viewPt:e];
    printf("MouseDown:    btn=1  pos=(%.1f,%.1f)  clicks=%ld\n",
           p.x, p.y, (long)e.clickCount);
}
- (void)rightMouseUp:(NSEvent *)e {
    NSPoint p = [self viewPt:e];
    printf("MouseUp:      btn=1  pos=(%.1f,%.1f)  clicks=%ld\n",
           p.x, p.y, (long)e.clickCount);
}
- (void)rightMouseDragged:(NSEvent *)e {
    NSPoint p = [self viewPt:e];
    printf("MouseDragged: btn=1  pos=(%.1f,%.1f)\n", p.x, p.y);
}

- (void)otherMouseDown:(NSEvent *)e {
    NSPoint p = [self viewPt:e];
    printf("MouseDown:    btn=%ld  pos=(%.1f,%.1f)  clicks=%ld\n",
           (long)e.buttonNumber, p.x, p.y, (long)e.clickCount);
}
- (void)otherMouseUp:(NSEvent *)e {
    NSPoint p = [self viewPt:e];
    printf("MouseUp:      btn=%ld  pos=(%.1f,%.1f)  clicks=%ld\n",
           (long)e.buttonNumber, p.x, p.y, (long)e.clickCount);
}
- (void)otherMouseDragged:(NSEvent *)e {
    NSPoint p = [self viewPt:e];
    printf("MouseDragged: btn=%ld  pos=(%.1f,%.1f)\n",
           (long)e.buttonNumber, p.x, p.y);
}

- (void)scrollWheel:(NSEvent *)e {
    printf("ScrollWheel:  dx=%.2f  dy=%.2f\n",
           e.scrollingDeltaX, e.scrollingDeltaY);
}

// ── NSAccessibility ───────────────────────────────────────────────────────────

- (BOOL)isAccessibilityElement             { return YES; }
- (NSAccessibilityRole)accessibilityRole   { return NSAccessibilityGroupRole; }
- (NSString *)accessibilityRoleDescription { return @"canvas"; }
- (NSString *)accessibilityLabel           { return @"MiniApp Canvas"; }
- (NSString *)accessibilityHelp            { return @"Displays the application content."; }

- (id)accessibilityValue {
    return [[self computeLines] componentsJoinedByString:@" | "];
}

// Returns a flat list of static-text child elements, one per display line.
- (NSArray *)accessibilityChildren {
    NSArray<NSString *> *lines = [self computeLines];
    NSFont *font = [self textFont];
    NSDictionary *attrs = @{NSFontAttributeName: font};

    const CGFloat kGap = 6.0;
    CGFloat totalH = 0.0;
    NSMutableArray<NSValue *> *szArr = [NSMutableArray arrayWithCapacity:lines.count];
    for (NSString *l in lines) {
        NSSize s = [l sizeWithAttributes:attrs];
        [szArr addObject:[NSValue valueWithSize:s]];
        totalH += s.height;
    }
    if (lines.count > 1) totalH += kGap * (CGFloat)(lines.count - 1);

    CGFloat bh = self.bounds.size.height;
    CGFloat bw = self.bounds.size.width;
    CGFloat topY = (bh + totalH) / 2.0;
    CGFloat curY = topY;

    NSMutableArray *children = [NSMutableArray arrayWithCapacity:lines.count];
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSSize s = [szArr[i] sizeValue];
        curY -= s.height;
        NSRect viewRect = NSMakeRect((bw - s.width) / 2.0, curY, s.width, s.height);
        // Convert view rect → window coords → screen coords for accessibility.
        NSRect winRect    = [self convertRect:viewRect toView:nil];
        NSRect screenRect = [self.window convertRectToScreen:winRect];
        NSAccessibilityElement *el = [NSAccessibilityElement
            accessibilityElementWithRole:NSAccessibilityStaticTextRole
                                   frame:screenRect
                                   label:lines[i]
                                  parent:self];
        [children addObject:el];
        if (i + 1 < lines.count) curY -= kGap;
    }
    return children;
}

- (NSArray *)accessibilityCustomActions {
    // Expose two named actions for assistive-technology clients.
    NSAccessibilityCustomAction *press =
        [[NSAccessibilityCustomAction alloc]
         initWithName:@"Press"
              handler:^BOOL{ printf("Accessibility: press action\n"); return YES; }];
    NSAccessibilityCustomAction *info =
        [[NSAccessibilityCustomAction alloc]
         initWithName:@"Get Info"
              handler:^BOOL{ printf("Accessibility: getInfo action\n"); return YES; }];
    return @[press, info];
}

- (BOOL)accessibilityPerformPress {
    printf("Accessibility: press on canvas\n");
    return YES;
}

- (BOOL)accessibilityPerformShowMenu {
    printf("Accessibility: showMenu on canvas\n");
    return YES;
}

@end  // CanvasView

// ─────────────────────────────────────────────────────────────────────────────
// AppDelegate
// ─────────────────────────────────────────────────────────────────────────────

// Unique address used as the associated-object key for WindowState.
static const char kWSKey;

@interface AppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property (nonatomic, strong) NSHashTable<NSWindow *> *openWindows;
@end

@implementation AppDelegate

- (instancetype)init {
    if ((self = [super init])) _openWindows = [NSHashTable weakObjectsHashTable ];
    return self;
}

// ── window factory ────────────────────────────────────────────────────────────

- (NSWindow *)makeWindowWithTitle:(NSString *)title
                             size:(NSSize)sz
                             text:(nullable NSString *)text
                        resizable:(BOOL)resizable {
    NSWindowStyleMask mask = NSWindowStyleMaskTitled
                           | NSWindowStyleMaskClosable
                           | NSWindowStyleMaskMiniaturizable;
    if (resizable) mask |= NSWindowStyleMaskResizable;

    NSWindow *win = [[NSWindow alloc]
                     initWithContentRect:NSMakeRect(0, 0, sz.width, sz.height)
                               styleMask:mask
                                 backing:NSBackingStoreBuffered
                                   defer:NO];
    win.title              = title;
    win.releasedWhenClosed = NO;   // ARC owns the lifetime; system must not add an extra release
    win.delegate           = self;
    [win setAcceptsMouseMovedEvents:YES];
    [win center];

    WindowState *ws = [[WindowState alloc] init];
    ws.size = sz;
    [gApp.windows addObject:ws];
    objc_setAssociatedObject(win, &kWSKey, ws, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    CanvasView *canvas = [[CanvasView alloc]
                          initWithFrame:NSMakeRect(0, 0, sz.width, sz.height)
                               winState:ws
                              fixedText:text];
    win.contentView = canvas;
    [win makeFirstResponder:canvas];

    [_openWindows addObject:win];
    printf("Window opened:  '%s'  %.0fx%.0f\n",
           [title UTF8String], sz.width, sz.height);
    return win;
}

- (void)openMainWindow {
    NSWindow *win = [self makeWindowWithTitle:@"MiniApp"
                                         size:NSMakeSize(gWindowWidth, gWindowHeight)
                                         text:nil
                                    resizable:YES];
    [win makeKeyAndOrderFront:nil];
}

// ── actions ───────────────────────────────────────────────────────────────────

- (IBAction)newWindow:(id)sender {
    (void)sender;
    printf("Action: New Window\n");
    [self openMainWindow];
}

- (IBAction)closeWindow:(id)sender {
    printf("Action: Close Window\n");
    NSWindow *kw = [NSApp keyWindow];
    if (kw) [kw performClose:sender];
}

- (IBAction)showAbout:(id)sender {
    (void)sender;
    printf("Action: About MiniApp\n");
    NSWindow *win = [self makeWindowWithTitle:@"About MiniApp"
                                         size:NSMakeSize(400, 220)
                                         text:@"Mini App 1.0"
                                    resizable:NO];
    [win makeKeyAndOrderFront:nil];
}

- (IBAction)quit:(id)sender {
    printf("Action: Quit\n");
    [NSApp terminate:sender];
}

// ── menu bar setup ────────────────────────────────────────────────────────────

- (void)buildMenus {
    NSMenu *bar = [[NSMenu alloc] init];
    [NSApp setMainMenu:bar];

    // ── MiniApp menu ──────────────────────────────────────────────────────────
    NSMenuItem *appMI = [[NSMenuItem alloc] initWithTitle:@"MiniApp"
                                                   action:NULL
                                            keyEquivalent:@""];
    [bar addItem:appMI];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"MiniApp"];
    appMI.submenu = appMenu;

    NSMenuItem *aboutMI = [[NSMenuItem alloc] initWithTitle:@"About MiniApp"
                                                     action:@selector(showAbout:)
                                              keyEquivalent:@""];
    aboutMI.target = self;
    [appMenu addItem:aboutMI];

    [appMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitMI = [[NSMenuItem alloc] initWithTitle:@"Quit"
                                                    action:@selector(quit:)
                                             keyEquivalent:@"q"];
    quitMI.target = self;
    [appMenu addItem:quitMI];

    // ── File menu ─────────────────────────────────────────────────────────────
    NSMenuItem *fileMI = [[NSMenuItem alloc] initWithTitle:@"File"
                                                    action:NULL
                                             keyEquivalent:@""];
    [bar addItem:fileMI];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
    fileMI.submenu = fileMenu;

    NSMenuItem *newMI = [[NSMenuItem alloc] initWithTitle:@"New Window"
                                                   action:@selector(newWindow:)
                                            keyEquivalent:@"n"];
    newMI.target = self;
    [fileMenu addItem:newMI];

    NSMenuItem *closeMI = [[NSMenuItem alloc] initWithTitle:@"Close Window"
                                                     action:@selector(closeWindow:)
                                              keyEquivalent:@"w"];
    closeMI.target = self;
    [fileMenu addItem:closeMI];
}

// ── NSApplicationDelegate ─────────────────────────────────────────────────────

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    (void)n;
    [self buildMenus];
    [self openMainWindow];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app {
    (void)app;
    return YES;
}

// ── NSWindowDelegate ──────────────────────────────────────────────────────────

- (WindowState *)wsForWindow:(NSWindow *)win {
    return objc_getAssociatedObject(win, &kWSKey);
}

- (void)windowDidResize:(NSNotification *)n {
    NSWindow *win = n.object;
    NSSize sz = win.contentView.bounds.size;
    [self wsForWindow:win].size = sz;
    printf("Window resized: '%s'  %.0fx%.0f\n",
           [win.title UTF8String], sz.width, sz.height);
    // CanvasView.setFrameSize: handles the actual bitmap redraw.
}

- (void)windowDidMove:(NSNotification *)n {
    NSWindow *win = n.object;
    NSPoint o = win.frame.origin;
    printf("Window moved:   '%s'  origin=(%.0f,%.0f)\n",
           [win.title UTF8String], o.x, o.y);
}

- (void)windowDidBecomeKey:(NSNotification *)n {
    NSWindow *win = n.object;
    // Clear focused flag on all windows, then set it on this one.
    for (NSWindow *w in _openWindows) [self wsForWindow:w].focused = NO;
    [self wsForWindow:win].focused = YES;
    printf("Window focused: '%s'\n", [win.title UTF8String]);
}

- (void)windowDidResignKey:(NSNotification *)n {
    NSWindow *win = n.object;
    [self wsForWindow:win].focused = NO;
    printf("Window blurred: '%s'\n", [win.title UTF8String]);
}

- (void)windowDidBecomeMain:(NSNotification *)n {
    printf("Window main:    '%s'\n", [((NSWindow *)n.object).title UTF8String]);
}

- (void)windowDidResignMain:(NSNotification *)n {
    printf("Window !main:   '%s'\n", [((NSWindow *)n.object).title UTF8String]);
}

- (void)windowDidMiniaturize:(NSNotification *)n {
    printf("Window minimized:   '%s'\n", [((NSWindow *)n.object).title UTF8String]);
}

- (void)windowDidDeminiaturize:(NSNotification *)n {
    printf("Window unminimized: '%s'\n", [((NSWindow *)n.object).title UTF8String]);
}

- (void)windowWillClose:(NSNotification *)n {
    NSWindow *win = n.object;
    WindowState *ws = [self wsForWindow:win];
    if (ws) [gApp.windows removeObject:ws];
    [_openWindows removeObject:win];
    printf("Window closed:  '%s'\n", [win.title UTF8String]);
}

@end  // AppDelegate

// ─────────────────────────────────────────────────────────────────────────────
// main()
// ─────────────────────────────────────────────────────────────────────────────

int main(int argc, const char *argv[]) {
    // ← First action: record the startup timestamp.
    gMainStartTime = ts_now();

    // ── Environment variables ─────────────────────────────────────────────────
    const char *sv = getenv("STARTUP");
    if (sv && *sv) gStartupEnvTime = atof(sv);

    const char *bv = getenv("BENCHMARK");
    if (bv && strcmp(bv, "quit") == 0) gBenchmarkQuit = YES;

    // ── Command-line arguments ────────────────────────────────────────────────
    for (int i = 1; i < argc; i++) {
        if ((strcmp(argv[i], "-g") == 0 || strcmp(argv[i], "--geometry") == 0)
                && i + 1 < argc) {
            const char *geom = argv[++i];
            const char *xpos = strchr(geom, 'x');
            if (xpos) {
                NSInteger w = (NSInteger)atol(geom);
                NSInteger h = (NSInteger)atol(xpos + 1);
                if (w > 0) gWindowWidth  = w;
                if (h > 0) gWindowHeight = h;
            } else {
                fprintf(stderr, "MiniApp: bad geometry '%s' (expected WxH)\n", geom);
            }
        } else {
            fprintf(stderr, "MiniApp: unknown argument '%s'\n", argv[i]);
        }
    }

    // ── Per-application state ─────────────────────────────────────────────────
    gApp = [[AppState alloc] init];
    gApp.startupTime = gMainStartTime;

    printf("Startup: %s\n", [ts_iso(gMainStartTime) UTF8String]);
    if (gStartupEnvTime > 0.0) {
        printf("STARTUP env: %s  delta=+%.6f s\n",
               [dbl_iso(gStartupEnvTime) UTF8String],
               ts_sec(gMainStartTime) - gStartupEnvTime);
    }
    if (gBenchmarkQuit) printf("Benchmark mode: quit after first frame\n");
    printf("Window size: %ldx%ld\n", (long)gWindowWidth, (long)gWindowHeight);

    // ── Run the application ───────────────────────────────────────────────────
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];

        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;

        [app activateIgnoringOtherApps:YES];
        [app run];
    }
    return 0;
}
