#import "Navigation.h"
#import "NoteText.h"
#import "Preview.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <mach/mach.h>
#import <sys/resource.h>

extern char *rn_command(void *model, const char *request);
extern void rn_free(char *reply);

@interface RNApp : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate,
                             NSMenuItemValidation, RNTextActions, RNNavigationDelegate>
@property void *model;
@property(strong) NSWindow *window;
@property(strong) RNText *text;
@property(strong) NSScrollView *scroll;
@property(strong) NSTextField *status;
@property(strong) NSButton *editButton, *saveButton, *pinButton, *sidebarButton;
@property(strong) NSStatusItem *menuBarItem;
@property(strong) RNNavigation *navigation;
@property(strong) NSLayoutConstraint *sideWidth, *documentLeading;
@property(copy) NSDictionary *config, *view, *colors;
@property(copy) NSString *pendingFile;
@property(copy) NSNumber *activeBlock;
@property BOOL editing, pendingInput, scheduled, closed;
@end

static NSColor *RGB(NSNumber *number) {
    unsigned n = number.unsignedIntValue;
    return [NSColor colorWithSRGBRed:((n >> 16) & 255) / 255.0
                               green:((n >> 8) & 255) / 255.0
                                blue:(n & 255) / 255.0
                               alpha:1];
}
static void alert(NSString *title, NSString *message) {
    NSAlert *a = [NSAlert new];
    a.messageText = title;
    a.informativeText = message;
    [a runModal];
}
void rn_fatal(const char *message) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        alert(@"Rusty Note could not start", @(message));
    }
}

@implementation RNApp
- (NSDictionary *)request:(NSDictionary *)request {
    NSData *data = [NSJSONSerialization dataWithJSONObject:request options:0 error:NULL];
    NSString *string = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!string)
        return @{@"error" : @"Native input could not be encoded. The original was not saved."};
    char *raw = rn_command(self.model, string.UTF8String);
    NSDictionary *reply = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:raw
                                                                                 length:strlen(raw)]
                                                          options:0
                                                            error:NULL];
    rn_free(raw);
    return reply ?: @{@"error" : @"Invalid response from the document model."};
}
- (NSDictionary *)checked:(NSDictionary *)cmd {
    NSDictionary *reply = [self request:cmd];
    if (reply[@"error"]) {
        alert(@"Rusty Note", reply[@"error"]);
        return nil;
    }
    return reply;
}
- (NSMenu *)menu:(NSString *)name in:(NSMenu *)bar {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:name];
    [bar addItemWithTitle:name action:nil keyEquivalent:@""].submenu = menu;
    return menu;
}
- (void)makeMenus {
    NSMenu *bar = [NSMenu new];
    NSApp.mainMenu = bar;
    NSMenu *app = [self menu:@"Rusty Note" in:bar];
    [app addItemWithTitle:@"Hide Rusty Note" action:@selector(hide:) keyEquivalent:@"h"];
    [app addItemWithTitle:@"Quit Rusty Note" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenu *file = [self menu:@"File" in:bar];
    [file addItemWithTitle:@"New Note" action:@selector(newNote:) keyEquivalent:@"n"].target = self;
    [file addItemWithTitle:@"Open…" action:@selector(choose:) keyEquivalent:@"o"].target = self;
    [file addItemWithTitle:@"Quick Open…" action:@selector(quickOpen:) keyEquivalent:@"p"].target = self;
    [file addItemWithTitle:@"Choose Workspace Folder…" action:@selector(chooseWorkspace:) keyEquivalent:@"O"]
        .target = self;
    NSString *f2 = [NSString stringWithFormat:@"%C", (unichar)NSF2FunctionKey];
    NSMenuItem *rename = [file addItemWithTitle:@"Rename Current Note…"
                                         action:@selector(renameNote:)
                                  keyEquivalent:f2];
    rename.keyEquivalentModifierMask = 0;
    rename.target = self;
    [file addItemWithTitle:@"Save" action:@selector(save:) keyEquivalent:@"s"].target = self;
    [file addItemWithTitle:@"Export Recovery Copy…" action:@selector(exportCopy:) keyEquivalent:@""].target =
        self;
    [file addItemWithTitle:@"Reload from Disk" action:@selector(reload:) keyEquivalent:@"r"].target = self;
    [file addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
    NSMenu *edit = [self menu:@"Edit" in:bar];
    [edit addItemWithTitle:@"Undo" action:@selector(history:) keyEquivalent:@"z"].target = self;
    NSMenuItem *redo = [edit addItemWithTitle:@"Redo" action:@selector(history:) keyEquivalent:@"Z"];
    redo.target = self;
    redo.tag = 1;
    [edit addItem:NSMenuItem.separatorItem];
    [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    [edit addItemWithTitle:@"Find…" action:@selector(performTextFinderAction:) keyEquivalent:@"f"].tag =
        NSTextFinderActionShowFindInterface;
    [edit addItemWithTitle:@"Edit Block" action:@selector(editBlock:) keyEquivalent:@"e"].target = self;
    [edit addItemWithTitle:@"Return to Preview" action:@selector(finish:) keyEquivalent:@"\r"].target = self;
    NSMenuItem *source = [edit addItemWithTitle:@"Edit Markdown Source"
                                         action:@selector(editSource:)
                                  keyEquivalent:@"e"];
    source.keyEquivalentModifierMask = NSEventModifierFlagOption | NSEventModifierFlagCommand;
    source.target = self;
    for (NSUInteger i = 0; i < 2; ++i) {
        NSString *key =
            [NSString stringWithFormat:@"%C", (unichar)(i ? NSDownArrowFunctionKey : NSUpArrowFunctionKey)];
        NSMenuItem *item = [edit addItemWithTitle:i ? @"Edit Next Block" : @"Edit Previous Block"
                                           action:@selector(moveBlock:)
                                    keyEquivalent:key];
        item.keyEquivalentModifierMask = NSEventModifierFlagOption;
        item.target = self;
        item.tag = i;
    }
    [edit addItemWithTitle:@"Bold" action:@selector(mark:) keyEquivalent:@"b"].target = self;
    NSMenuItem *italic = [edit addItemWithTitle:@"Italic" action:@selector(mark:) keyEquivalent:@"i"];
    italic.target = self;
    italic.tag = 1;
    NSMenu *view = [self menu:@"View" in:bar];
    [view addItemWithTitle:@"Show Sidebar" action:@selector(toggleSidebar:) keyEquivalent:@"E"].target = self;
    [view addItemWithTitle:@"Keep on Top" action:@selector(pin:) keyEquivalent:@""].target = self;
    [view addItemWithTitle:@"Switch Theme" action:@selector(theme:) keyEquivalent:@""].target = self;
    for (NSArray *v in
         @[ @[ @"Larger Text", @"=", @1 ], @[ @"Smaller Text", @"-", @-1 ], @[ @"Actual Size", @"0", @0 ] ]) {
        NSMenuItem *item = [view addItemWithTitle:v[0] action:@selector(zoom:) keyEquivalent:v[1]];
        item.target = self;
        item.tag = [v[2] integerValue];
    }
}
- (NSButton *)button:(NSString *)name icon:(NSString *)icon action:(SEL)selector {
    NSButton *button = [NSButton buttonWithTitle:name target:self action:selector];
    if (icon) {
        button.image = [NSImage imageWithSystemSymbolName:icon accessibilityDescription:name];
        if (button.image)
            button.imagePosition = NSImageOnly;
    }
    button.bezelStyle = NSBezelStyleRounded;
    button.toolTip = name;
    [button setAccessibilityLabel:name];
    return button;
}
- (void)setButton:(NSButton *)button title:(NSString *)title symbol:(NSString *)symbol hint:(NSString *)hint {
    button.title = title;
    button.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:title];
    button.imagePosition = button.image ? NSImageOnly : NSNoImage;
    button.toolTip = hint;
    [button setAccessibilityLabel:title];
}
- (void)showNoteWindow:(id)sender {
    [NSRunningApplication.currentApplication activateWithOptions:0];
    [self.window makeKeyAndOrderFront:nil];
}
- (void)makeMenuBarItem {
    self.menuBarItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSURL *resource = [NSBundle.mainBundle URLForResource:@"AppIcon" withExtension:@"icns"];
    NSImage *icon = resource ? [[NSImage alloc] initWithContentsOfURL:resource]
                             : [[NSImage imageNamed:NSImageNameApplicationIcon] copy];
    icon.size = NSMakeSize(18, 18);
    self.menuBarItem.button.image = icon;
    self.menuBarItem.button.toolTip = @"Rusty Note";
    [self.menuBarItem.button setAccessibilityLabel:@"Rusty Note"];
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:@"Show Note" action:@selector(showNoteWindow:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Hide Rusty Note" action:@selector(hide:) keyEquivalent:@""].target = NSApp;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Quit Rusty Note" action:@selector(terminate:) keyEquivalent:@""].target = NSApp;
    self.menuBarItem.menu = menu;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    self.config = [self checked:@{@"cmd" : @"config"}];
    [self makeMenus];
    self.window =
        [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, [self.config[@"width"] intValue],
                                                         [self.config[@"height"] intValue])
                                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                      backing:NSBackingStoreBuffered
                                        defer:NO];
    self.window.releasedWhenClosed = NO;
    self.window.delegate = self;
    self.window.contentMinSize = NSMakeSize(320, 280);
    self.window.tabbingMode = NSWindowTabbingModeDisallowed;
    [self.window center];
    [self makeMenuBarItem];
    self.navigation = [[RNNavigation alloc] initWithDelegate:self];
    self.sidebarButton = [self button:@"Show Sidebar" icon:@"sidebar.left" action:@selector(toggleSidebar:)];
    [self.sidebarButton setButtonType:NSButtonTypePushOnPushOff];
    self.editButton = [self button:@"Edit Block" icon:@"pencil" action:@selector(editOrFinish:)];
    self.saveButton = [self button:@"Save" icon:@"square.and.arrow.down" action:@selector(save:)];
    self.pinButton = [self button:@"Keep on Top" icon:@"pin" action:@selector(pin:)];
    [self.pinButton setButtonType:NSButtonTypePushOnPushOff];
    NSButton *new = [ self button : @"New Note" icon : @"plus" action : @selector(newNote:) ];
    new.hidden = [ self.config[@"reader"] boolValue ];
    NSView *spacer = [NSView new];
    [spacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *tools = [NSStackView stackViewWithViews:@[
        self.sidebarButton, new, [ self button : @"Open Note" icon : @"folder" action : @selector(choose:) ],
        [ self button : @"Quick Open" icon : @"magnifyingglass" action : @selector(quickOpen:) ],
        self.editButton, self.saveButton, spacer, self.pinButton,
        [ self button : @"Switch Theme" icon : @"circle.lefthalf.filled" action : @selector(theme:) ]
    ]];
    tools.spacing = 3;
    self.scroll = [RNText scrollableTextView];
    self.text = (RNText *)self.scroll.documentView;
    self.text.delegate = self;
    self.text.actions = self;
    self.text.textContainerInset = NSMakeSize(18, 13);
    self.text.usesFindBar = YES;
    self.text.automaticQuoteSubstitutionEnabled = NO;
    self.text.automaticDashSubstitutionEnabled = NO;
    self.text.automaticTextReplacementEnabled = NO;
    self.text.automaticSpellingCorrectionEnabled = NO;
    self.text.automaticLinkDetectionEnabled = NO;
    self.text.importsGraphics = NO;
    self.text.usesFontPanel = NO;
    self.status = [NSTextField labelWithString:@""];
    self.status.lineBreakMode = NSLineBreakByTruncatingTail;
    self.status.font = [NSFont systemFontOfSize:11];
    NSView *root = self.window.contentView;
    NSView *side = self.navigation.view;
    self.sideWidth = [side.widthAnchor constraintEqualToConstant:124];
    self.documentLeading = [self.scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor];
    for (NSView *v in @[ tools, side, self.scroll, self.status ]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:v];
    }
    [NSLayoutConstraint activateConstraints:@[
        [tools.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:10],
        [tools.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-10],
        [tools.topAnchor constraintEqualToAnchor:root.topAnchor constant:7],
        [self.scroll.topAnchor constraintEqualToAnchor:tools.bottomAnchor constant:8], self.documentLeading,
        self.sideWidth, [side.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [side.topAnchor constraintEqualToAnchor:self.scroll.topAnchor],
        [side.bottomAnchor constraintEqualToAnchor:self.scroll.bottomAnchor],
        [self.scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [self.status.topAnchor constraintEqualToAnchor:self.scroll.bottomAnchor constant:6],
        [self.status.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:14],
        [self.status.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-12],
        [self.status.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-7]
    ]];
    [self layoutSidebar];
    [self applyTheme];
    [self show:[self checked:@{@"cmd" : @"view"}] reset:YES];
    [self.window makeKeyAndOrderFront:nil];
    [NSRunningApplication.currentApplication activateWithOptions:0];
    NSString *initial = self.pendingFile ?: self.config[@"initial"];
    self.pendingFile = nil;
    if ([initial isKindOfClass:NSString.class] && ![initial isEqual:self.view[@"path"]])
        [self openPath:initial];
    else if ([self.config[@"sourceMode"] boolValue] && [self hasFile])
        [self editSource:nil];
    if ([self.config[@"capture"] isKindOfClass:NSString.class])
        [self performSelector:@selector(smokeCapture) withObject:nil afterDelay:0.6];
}
- (void)focusDocument {
    [self.window makeFirstResponder:self.text];
}
- (void)layoutSidebar {
    BOOL open = [self.config[@"sidebarOpen"] boolValue];
    CGFloat width = MIN(220, MAX(124, floor(self.window.contentView.bounds.size.width * 0.31)));
    self.sideWidth.constant = width;
    self.documentLeading.constant = open ? width + 1 : 0;
    self.navigation.view.hidden = !open;
    self.sidebarButton.state = open ? NSControlStateValueOn : NSControlStateValueOff;
}
- (void)windowDidResize:(NSNotification *)note {
    [self layoutSidebar];
}
- (BOOL)canNavigate {
    if (!self.text.composing)
        return YES;
    [self message:@"Finish or cancel text composition first" error:YES];
    return NO;
}
- (void)toggleSidebar:(id)sender {
    if (![self canNavigate])
        return;
    BOOL open = ![self.config[@"sidebarOpen"] boolValue];
    NSDictionary *config = [self checked:@{@"cmd" : @"sidebar", @"open" : @(open)}];
    if (!config)
        return;
    self.config = config;
    [self layoutSidebar];
    if (open)
        [self.navigation refreshForPath:[self hasFile] ? self.view[@"path"] : nil];
    else
        [self focusDocument];
}
- (void)chooseWorkspace:(id)sender {
    if (![self canNavigate])
        return;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.prompt = @"Choose Workspace";
    if ([panel runModal] != NSModalResponseOK)
        return;
    if (![self checked:@{@"cmd" : @"workspace", @"path" : panel.URL.path}])
        return;
    if ([self.config[@"sidebarOpen"] boolValue])
        [self.navigation refreshForPath:[self hasFile] ? self.view[@"path"] : nil];
    else
        [self toggleSidebar:nil];
}
- (void)quickOpen:(id)sender {
    if ([self canNavigate])
        [self.navigation quickOpen:sender];
}
// One-shot, read-only validation. Capture only our own window; no screen recording permission.
- (void)smokeCapture {
    NSView *frame = self.window.contentView.superview;
    [self.window displayIfNeeded];
    NSBitmapImageRep *rep = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
    [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:rep];
    NSError *error = nil;
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (![self hasFile] || ![png writeToFile:self.config[@"capture"]
                                     options:NSDataWritingWithoutOverwriting
                                       error:&error]) {
        fprintf(stderr, "Capture failed: %s\n", error.localizedDescription.UTF8String ?: "no note or image");
        exit(1);
    }
    NSUInteger before = self.text.paints;
    struct rusage start;
    getrusage(RUSAGE_SELF, &start);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        struct rusage end;
        getrusage(RUSAGE_SELF, &end);
        double cpu =
            (end.ru_utime.tv_sec - start.ru_utime.tv_sec + end.ru_stime.tv_sec - start.ru_stime.tv_sec) +
            (end.ru_utime.tv_usec - start.ru_utime.tv_usec + end.ru_stime.tv_usec - start.ru_stime.tv_usec) /
                1e6;
        task_vm_info_data_t vm = {0};
        mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
        task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &n);
        printf("idle_1s cpu_s=%.4f resident_bytes=%llu phys_footprint_bytes=%llu text_draws=%lu\n", cpu,
               vm.resident_size, vm.phys_footprint, (unsigned long)(self.text.paints - before));
        [NSApp terminate:nil];
    });
}
- (BOOL)application:(NSApplication *)app openFile:(NSString *)path {
    if (!self.view) {
        self.pendingFile = path;
        return YES;
    }
    [self.window makeKeyAndOrderFront:nil];
    return [self openPath:path];
}
- (BOOL)hasFile {
    return [self.view[@"path"] isKindOfClass:NSString.class];
}
- (void)message:(NSString *)text error:(BOOL)error {
    self.status.stringValue = text;
    self.status.toolTip = text;
    self.status.textColor = self.colors[error ? @"error" : @"muted"];
}
- (void)applyTheme {
    NSMutableDictionary *colors = [NSMutableDictionary new];
    [self.config[@"palette"] enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSNumber *value, BOOL *stop) {
        colors[key] = RGB(value);
    }];
    self.colors = colors;
    BOOL light = [self.config[@"light"] boolValue], pinned = [self.config[@"pinned"] boolValue];
    self.window.appearance =
        [NSAppearance appearanceNamed:light ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    self.window.backgroundColor = colors[@"background"];
    self.window.level = pinned ? NSFloatingWindowLevel : NSNormalWindowLevel;
    self.pinButton.state = pinned ? NSControlStateValueOn : NSControlStateValueOff;
    self.text.backgroundColor = colors[@"card"];
    self.scroll.backgroundColor = colors[@"card"];
    self.text.insertionPointColor = colors[@"accent"];
    self.text.linkTextAttributes = @{
        NSForegroundColorAttributeName : colors[@"accent"],
        NSUnderlineStyleAttributeName : @(NSUnderlineStyleSingle)
    };
}
- (void)show:(NSDictionary *)view reset:(BOOL)reset {
    if (!view)
        return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkpoint) object:nil];
    self.scheduled = NO;
    BOOL changedFile = ![view[@"path"] isEqual:self.view[@"path"]];
    self.editing = NO;
    self.activeBlock = nil;
    self.pendingInput = NO;
    self.view = view;
    [self.text endInput];
    BOOL file = [self hasFile], reader = [self.config[@"reader"] boolValue],
         dirty = [view[@"dirty"] boolValue];
    NSString *path = file ? view[@"path"] : nil;
    NSPoint origin = reset ? NSZeroPoint : self.scroll.contentView.bounds.origin;
    self.window.title = file ? path.lastPathComponent : @"Rusty Note";
    self.window.representedURL = file ? [NSURL fileURLWithPath:path] : nil;
    self.window.documentEdited = dirty;
    [self setButton:self.editButton
              title:@"Edit Block"
             symbol:@"pencil"
               hint:@"Edit a visible text block (⌘E)"];
    BOOL missing = [view[@"missingOriginal"] boolValue];
    [self setButton:self.saveButton
              title:missing ? @"Export Recovery Copy" : @"Save"
             symbol:missing ? @"square.and.arrow.up" : @"square.and.arrow.down"
               hint:missing ? @"Export the draft to a new Markdown file" : @"Save to the original (⌘S)"];
    self.editButton.hidden = reader;
    self.editButton.enabled = file;
    self.saveButton.hidden = reader;
    self.saveButton.enabled = dirty || missing;
    if (file && [view[@"blocks"] count]) {
        [self.text.textStorage
            setAttributedString:RNPreview(view[@"blocks"], self.window.representedURL, self.colors,
                                          [self.config[@"zoom"] doubleValue])];
    } else {
        NSString *empty = file     ? @"This note is empty."
                          : reader ? @"Open a Markdown note to start."
                                   : @"Create a note or open an existing Markdown file.";
        [self.text.textStorage
            setAttributedString:[[NSAttributedString alloc]
                                    initWithString:empty
                                        attributes:@{
                                            NSFontAttributeName : [NSFont systemFontOfSize:16],
                                            NSForegroundColorAttributeName : self.colors[@"muted"]
                                        }]];
    }
    if (reset)
        self.text.selectedRange = NSMakeRange(0, 0);
    [self focusDocument];
    [self.text scrollPoint:origin];
    [self message:missing  ? @"Original missing · Export a copy with ⌘S; the recovery draft is retained"
                  : dirty  ? @"Draft · Save to update the original"
                  : reader ? @"Read-only"
                  : file   ? @"Double-click a text block or press ⌘E to edit"
                           : @"⌘O  Open     ⌘N  New note"
            error:NO];
    if (view[@"warning"])
        [self message:view[@"warning"] error:YES];
    if ((reset || changedFile) && [self.config[@"sidebarOpen"] boolValue])
        [self.navigation refreshForPath:path];
}
- (BOOL)beginBlock:(NSNumber *)index range:(NSRange)range caret:(NSUInteger)caret {
    NSDictionary *input = [self checked:@{@"cmd" : @"begin", @"block" : index ?: NSNull.null}];
    if (!input)
        return NO;
    NSUInteger prefix =
        index ? [self.view[@"blocks"][index.unsignedIntegerValue][@"prefix"] unsignedIntegerValue] : 0;
    if (index && range.length && [self.text.string characterAtIndex:NSMaxRange(range) - 1] == '\n')
        range.length--;
    prefix = MIN(prefix, range.length);
    range.location += prefix;
    range.length -= prefix;
    NSDictionary *attrs = @{
        NSFontAttributeName : index
            ? [NSFont systemFontOfSize:14 * [self.config[@"zoom"] doubleValue]]
            : [NSFont monospacedSystemFontOfSize:14 * [self.config[@"zoom"] doubleValue]
                                          weight:NSFontWeightRegular],
        NSForegroundColorAttributeName : self.colors[@"ink"],
        NSBackgroundColorAttributeName : self.colors[@"panel"]
    };
    [self.text beginInput:input replacing:range attributes:attrs caret:caret > prefix ? caret - prefix : 0];
    self.activeBlock = index;
    self.editing = YES;
    [self focusDocument];
    [self setButton:self.editButton
              title:@"Preview"
             symbol:@"checkmark"
               hint:@"Return to preview without saving the original (⌘Return)"];
    [self message:index ? @"Editing block · ⌥↑/↓ moves · ⌘Return previews"
                        : @"Editing Markdown source · ⌘Return previews"
            error:NO];
    return YES;
}
- (BOOL)editBlockAtCharacter:(NSUInteger)i {
    if (self.editing || [self.config[@"reader"] boolValue] || i >= self.text.string.length)
        return NO;
    NSRange range;
    NSNumber *index = [self.text.textStorage attribute:RNBlockIndexAttribute
                                               atIndex:i
                                 longestEffectiveRange:&range
                                               inRange:NSMakeRange(0, self.text.string.length)];
    if (!index || ![self.view[@"blocks"][index.unsignedIntegerValue][@"editable"] boolValue])
        return NO;
    return [self beginBlock:index range:range caret:i - range.location];
}
- (void)editBlock:(id)sender {
    if (![self hasFile] || [self.config[@"reader"] boolValue] || ![self canNavigate])
        return;
    if (self.editing) {
        [self focusDocument];
        return;
    }
    if (![self.view[@"blocks"] count]) {
        [self editSource:sender];
        return;
    }
    NSLayoutManager *layout = self.text.layoutManager;
    NSPoint origin = self.text.textContainerOrigin;
    NSRect visible = NSOffsetRect(self.text.visibleRect, -origin.x, -origin.y);
    NSRange glyphs = [layout glyphRangeForBoundingRect:visible inTextContainer:self.text.textContainer];
    NSRange chars = [layout characterRangeForGlyphRange:glyphs actualGlyphRange:NULL];
    NSUInteger selected = self.text.selectedRange.location;
    if (NSLocationInRange(selected, chars) && [self editBlockAtCharacter:selected])
        return;
    for (NSUInteger pos = chars.location; pos < NSMaxRange(chars);) {
        NSRange range;
        [self.text.textStorage attribute:RNBlockIndexAttribute
                                 atIndex:pos
                   longestEffectiveRange:&range
                                 inRange:chars];
        if ([self editBlockAtCharacter:pos])
            return;
        pos = NSMaxRange(range);
    }
    [self message:@"No editable block in view · Use Edit → Edit Markdown Source" error:NO];
}
- (void)editOrFinish:(id)sender {
    if (self.editing)
        [self finish:sender];
    else
        [self editBlock:sender];
}
- (void)editSource:(id)sender {
    if (![self hasFile] || [self.config[@"reader"] boolValue])
        return;
    if (self.editing) {
        if (!self.activeBlock) {
            [self focusDocument];
            return;
        }
        [self finish:sender];
        if (self.editing)
            return;
    }
    [self beginBlock:nil range:NSMakeRange(0, self.text.string.length) caret:0];
}
- (void)moveBlock:(NSMenuItem *)item {
    if (!self.activeBlock || ![self syncInput])
        return;
    NSNumber *index = [self checked:@{@"cmd" : @"neighbor", @"next" : item.tag ? @YES : @NO}][@"block"];
    if (![index isKindOfClass:NSNumber.class])
        return;
    NSDictionary *view = [self checked:@{@"cmd" : @"view"}];
    if (!view)
        return;
    [self show:view reset:NO];
    __block NSRange target = NSMakeRange(NSNotFound, 0);
    [self.text.textStorage enumerateAttribute:RNBlockIndexAttribute
                                      inRange:NSMakeRange(0, self.text.string.length)
                                      options:0
                                   usingBlock:^(NSNumber *value, NSRange range, BOOL *stop) {
                                       if ([value isEqual:index]) {
                                           target = range;
                                           *stop = YES;
                                       }
                                   }];
    if (target.location != NSNotFound)
        [self beginBlock:index range:target caret:0];
}
- (void)textDidChange:(NSNotification *)note {
    [self inputChanged];
}
- (void)inputChanged {
    if (!self.editing)
        return;
    self.pendingInput = YES;
    self.window.documentEdited = YES;
    self.saveButton.enabled = YES;
    if (!self.text.composing && !self.scheduled) {
        self.scheduled = YES;
        [self performSelector:@selector(checkpoint) withObject:nil afterDelay:0.5];
    }
}
- (BOOL)syncInput {
    if (self.text.composing) {
        [self message:@"Finish text composition before saving" error:YES];
        return NO;
    }
    if (!self.pendingInput)
        return YES;
    NSDictionary *cmd = [self.text updateCommand];
    if (!cmd) {
        [self message:@"Incomplete Unicode or invalid block range. Input retained; original not saved."
                error:YES];
        return NO;
    }
    NSDictionary *r = [self request:cmd];
    if (r[@"error"]) {
        [self message:r[@"error"] error:YES];
        return NO;
    }
    self.pendingInput = NO;
    self.window.documentEdited = [r[@"dirty"] boolValue];
    BOOL missing = [self.view[@"missingOriginal"] boolValue];
    self.saveButton.enabled = self.window.documentEdited || missing;
    [self message:missing                      ? @"Original missing · ⌘S exports a copy"
                  : self.window.documentEdited ? @"Draft · Save to update the original"
                                               : @"No unsaved changes"
            error:NO];
    return YES;
}
- (void)checkpoint {
    self.scheduled = NO;
    if (!self.text.composing)
        [self syncInput];
}
- (void)finish:(id)sender {
    if ([self syncInput])
        [self show:[self checked:@{@"cmd" : @"view"}] reset:NO];
}
- (BOOL)exportRecoveryCopy {
    if (![self syncInput])
        return NO;
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"md"] ];
    panel.nameFieldStringValue = [[self.view[@"path"] lastPathComponent].stringByDeletingPathExtension
        stringByAppendingString:@" (recovered).md"];
    panel.title = @"Export Recovery Copy";
    panel.message = @"Choose a new Markdown file. Your recovery draft will stay open.";
    if ([panel runModal] != NSModalResponseOK)
        return NO;
    if (![self checked:@{@"cmd" : @"export_copy", @"path" : panel.URL.path}])
        return NO;
    [self message:@"Copy exported · Recovery draft retained" error:NO];
    return YES;
}
- (void)exportCopy:(id)sender {
    [self exportRecoveryCopy];
}
- (BOOL)commitNote {
    if (![self syncInput]) {
        alert(@"Could not save", self.status.stringValue);
        return NO;
    }
    if ([self.view[@"missingOriginal"] boolValue])
        return [self exportRecoveryCopy];
    NSDictionary *r = [self request:@{@"cmd" : @"save"}];
    if (r[@"error"]) {
        NSDictionary *current = [self request:@{@"cmd" : @"view"}];
        if ([current[@"missingOriginal"] boolValue]) {
            self.view = current;
            return [self exportRecoveryCopy];
        }
        alert(@"Could not save", r[@"error"]);
        return NO;
    }
    [self show:[self checked:@{@"cmd" : @"view"}] reset:NO];
    if ([r[@"warning"] isKindOfClass:NSString.class])
        alert(@"Recovery warning", r[@"warning"]);
    return YES;
}
- (void)save:(id)sender {
    [self commitNote];
}
- (BOOL)mayLeave {
    if (![self canNavigate])
        return NO;
    if ([self.view[@"missingOriginal"] boolValue]) {
        NSAlert *a = [NSAlert new];
        a.messageText = @"Switch away from this recovery draft?";
        a.informativeText =
            @"Export a copy to keep working here, or explicitly discard the draft to switch notes.";
        [a addButtonWithTitle:@"Cancel"];
        [a addButtonWithTitle:@"Export Copy…"];
        [a addButtonWithTitle:@"Discard and Switch"];
        NSModalResponse choice = [a runModal];
        if (choice == NSAlertSecondButtonReturn)
            [self exportRecoveryCopy];
        return choice == NSAlertThirdButtonReturn;
    }
    if (!self.window.documentEdited && !self.pendingInput)
        return YES;
    NSAlert *a = [NSAlert new];
    a.messageText = @"Save changes to this note?";
    a.informativeText = @"The original Markdown file has not been updated.";
    [a addButtonWithTitle:@"Save"];
    [a addButtonWithTitle:@"Cancel"].keyEquivalent = @"\e";
    [a addButtonWithTitle:@"Discard"];
    NSModalResponse answer = [a runModal];
    return answer == NSAlertThirdButtonReturn || (answer == NSAlertFirstButtonReturn && [self commitNote] &&
                                                  ![self.view[@"missingOriginal"] boolValue]);
}
- (BOOL)openPath:(NSString *)path {
    if ([self.view[@"path"] isEqual:path]) {
        [self focusDocument];
        return YES;
    }
    return [self loadPath:path];
}
- (BOOL)loadPath:(NSString *)path {
    if (![self mayLeave])
        return NO;
    NSDictionary *v = [self checked:@{@"cmd" : @"open", @"path" : path}];
    if (!v)
        return NO;
    [self show:v reset:YES];
    if ([self.config[@"sourceMode"] boolValue])
        [self editSource:nil];
    return YES;
}
- (void)choose:(id)sender {
    if (![self canNavigate])
        return;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"md"] ];
    if ([panel runModal] == NSModalResponseOK)
        [self openPath:panel.URL.path];
}
- (void)newNote:(id)sender {
    if (![self mayLeave])
        return;
    NSDictionary *v = [self checked:@{@"cmd" : @"new"}];
    if (v) {
        [self show:v reset:YES];
        if ([self.config[@"sourceMode"] boolValue])
            [self editSource:nil];
        else
            [self editBlock:nil];
    }
}
- (void)reload:(id)sender {
    if ([self hasFile])
        [self loadPath:self.view[@"path"]];
    else
        [self.navigation refreshForPath:nil];
}
- (BOOL)canRename {
    if (![self hasFile] || [self.config[@"reader"] boolValue] || self.window.documentEdited ||
        self.pendingInput || self.text.composing || [self.view[@"missingOriginal"] boolValue])
        return NO;
    NSString *selection = self.navigation.view.hidden ? nil : self.navigation.selectedPath;
    return !selection || [selection isEqual:self.view[@"path"]];
}
- (void)renameNote:(id)sender {
    if (![self canRename]) {
        [self message:@"Open the selected note and save changes before renaming" error:YES];
        return;
    }
    NSString *path = self.view[@"path"];
    NSAlert *prompt = [NSAlert new];
    prompt.messageText = @"Rename Current Note";
    prompt.informativeText = path;
    NSTextField *name = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 300, 24)];
    name.stringValue = path.lastPathComponent.stringByDeletingPathExtension;
    [name setAccessibilityLabel:@"New note name"];
    prompt.accessoryView = name;
    [prompt addButtonWithTitle:@"Rename"];
    [prompt addButtonWithTitle:@"Cancel"].keyEquivalent = @"\e";
    prompt.window.initialFirstResponder = name;
    if ([prompt runModal] != NSAlertFirstButtonReturn)
        return;
    NSDictionary *v = [self checked:@{@"cmd" : @"rename", @"path" : path, @"name" : name.stringValue}];
    if (v) {
        [self show:v reset:YES];
        if ([self.config[@"sourceMode"] boolValue])
            [self editSource:nil];
    }
}
- (BOOL)closeNote {
    if (self.closed)
        return YES;
    if ([self.view[@"missingOriginal"] boolValue]) {
        if (![self syncInput])
            return NO;
    } else if (![self mayLeave])
        return NO;
    NSSize size = self.window.contentView.bounds.size;
    self.closed =
        [self checked:@{@"cmd" : @"close", @"width" : @((int)size.width), @"height" : @((int)size.height)}] !=
        nil;
    if (self.closed)
        [NSObject cancelPreviousPerformRequestsWithTarget:self];
    return self.closed;
}
- (BOOL)windowShouldClose:(NSWindow *)sender {
    return [self closeNote];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    return YES;
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    return [self closeNote] ? NSTerminateNow : NSTerminateCancel;
}
- (void)history:(NSMenuItem *)item {
    if (self.editing) {
        if (item.tag)
            [self.text.undoManager redo];
        else
            [self.text.undoManager undo];
    } else
        [self show:[self checked:@{@"cmd" : @"undo", @"redo" : (item.tag ? @YES : @NO)}] reset:NO];
}
- (void)mark:(NSMenuItem *)item {
    [self.text toggleEmphasis:item.tag != 0];
}
- (BOOL)textView:(NSTextView *)view clickedOnLink:(id)link atIndex:(NSUInteger)i {
    if (![link isKindOfClass:NSURL.class] || i >= view.string.length || self.text.composing)
        return YES;
    NSURL *url = link;
    if ([url.scheme isEqual:@"rustynote-task"]) {
        NSNumber *block = [view.textStorage attribute:RNBlockIndexAttribute atIndex:i effectiveRange:NULL];
        if (block && !self.editing && ![self.config[@"reader"] boolValue])
            [self show:[self checked:@{@"cmd" : @"task", @"block" : block}] reset:NO];
    } else if ([[self request:@{@"cmd" : @"safe_link", @"url" : url.absoluteString}][@"allowed"] boolValue]) {
        if (![NSWorkspace.sharedWorkspace openURL:url])
            [self message:@"Could not open link" error:YES];
    }
    return YES;
}
- (void)preferencesLight:(BOOL)light pinned:(BOOL)pinned zoom:(double)zoom {
    // Do not destroy native input/undo merely to change the floating level.
    BOOL redraw = light != [self.config[@"light"] boolValue] || zoom != [self.config[@"zoom"] doubleValue];
    if (redraw && ![self syncInput])
        return;
    NSDictionary *c = [self
        checked:@{@"cmd" : @"preferences", @"light" : @(light), @"pinned" : @(pinned), @"zoom" : @(zoom)}];
    if (c) {
        self.config = c;
        [self applyTheme];
        if (redraw)
            [self show:[self checked:@{@"cmd" : @"view"}] reset:NO];
    }
}
- (void)pin:(id)sender {
    [self preferencesLight:[self.config[@"light"] boolValue]
                    pinned:![self.config[@"pinned"] boolValue]
                      zoom:[self.config[@"zoom"] doubleValue]];
}
- (void)theme:(id)sender {
    [self preferencesLight:![self.config[@"light"] boolValue]
                    pinned:[self.config[@"pinned"] boolValue]
                      zoom:[self.config[@"zoom"] doubleValue]];
}
- (void)zoom:(NSMenuItem *)item {
    [self preferencesLight:[self.config[@"light"] boolValue]
                    pinned:[self.config[@"pinned"] boolValue]
                      zoom:item.tag ? [self.config[@"zoom"] doubleValue] + 0.1 * item.tag : 1];
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    SEL a = item.action;
    BOOL writable = ![self.config[@"reader"] boolValue];
    if (a == @selector(newNote:))
        return writable;
    BOOL missing = [self.view[@"missingOriginal"] boolValue];
    if (a == @selector(save:))
        return writable && (self.window.documentEdited || missing);
    if (a == @selector(exportCopy:))
        return writable && missing;
    if (a == @selector(renameNote:))
        return [self canRename];
    if (a == @selector(editBlock:) || a == @selector(editSource:) || a == @selector(history:))
        return writable && [self hasFile];
    if (a == @selector(finish:))
        return self.editing && !self.text.composing;
    if (a == @selector(moveBlock:))
        return self.activeBlock && !self.text.composing && self.window.firstResponder == self.text;
    if (a == @selector(mark:))
        return self.editing && !self.text.composing &&
               (self.text.styledInput || self.text.selectedRange.length);
    if (a == @selector(toggleSidebar:))
        item.state = self.sidebarButton.state;
    if (a == @selector(reload:))
        return [self hasFile];
    if (a == @selector(pin:))
        item.state = self.pinButton.state;
    return YES;
}
@end

void rn_app(void *model) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        RNApp *__attribute__((objc_precise_lifetime)) delegate = [RNApp new];
        delegate.model = model;
        NSApp.delegate = delegate;
        [NSApp run];
    }
}
