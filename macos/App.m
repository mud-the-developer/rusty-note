#import "Preview.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <mach/mach.h>
#import <sys/resource.h>

extern char *rn_command(void *model, const char *request);
extern void rn_free(char *reply);

@class RNText;
@interface RNApp
    : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate, NSMenuItemValidation>
@property void *model;
@property(strong) NSWindow *window;
@property(strong) RNText *text;
@property(strong) NSScrollView *scroll;
@property(strong) NSTextField *status;
@property(strong) NSButton *editButton, *saveButton, *pinButton;
@property(copy) NSDictionary *config, *view, *colors;
@property(copy) NSString *pendingFile, *newline;
@property BOOL editing, pendingInput, scheduled, closed;
@property NSUInteger start, tail;
- (void)beginBlock:(NSNumber *)index at:(NSRange)range;
- (void)finish:(id)sender;
@end

@interface RNText : NSTextView
@property(readonly) RNApp *owner;
@property NSUInteger paints;
@end
@implementation RNText
- (void)drawRect:(NSRect)rect {
    self.paints++;
    [super drawRect:rect];
}
- (RNApp *)owner {
    return (RNApp *)self.window.delegate;
}
- (void)mouseDown:(NSEvent *)event {
    if (!self.editable && event.clickCount == 2 && ![self.owner.config[@"reader"] boolValue]) {
        NSUInteger i = [self characterIndexForInsertionAtPoint:[self convertPoint:event.locationInWindow
                                                                         fromView:nil]];
        if (i < self.string.length) {
            NSRange range;
            NSNumber *block = [self.textStorage attribute:RNBlockIndexAttribute
                                                  atIndex:i
                                    longestEffectiveRange:&range
                                                  inRange:NSMakeRange(0, self.string.length)];
            if (block) {
                [self.owner beginBlock:block at:range];
                return;
            }
        }
    }
    [super mouseDown:event];
}
- (void)paste:(id)sender {
    [self pasteAsPlainText:sender];
}
- (void)cancelOperation:(id)sender {
    if (self.editable && !self.hasMarkedText)
        [self.owner finish:sender];
    else
        [super cancelOperation:sender];
}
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
    if (!string) return @{@"error" : @"Native input could not be encoded. The original was not saved."};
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
    [file addItemWithTitle:@"Save" action:@selector(save:) keyEquivalent:@"s"].target = self;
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
    [edit addItemWithTitle:@"Edit Source / Preview" action:@selector(toggleEdit:) keyEquivalent:@"e"].target =
        self;
    [edit addItemWithTitle:@"Bold" action:@selector(mark:) keyEquivalent:@"b"].target = self;
    NSMenuItem *italic = [edit addItemWithTitle:@"Italic" action:@selector(mark:) keyEquivalent:@"i"];
    italic.target = self;
    italic.tag = 1;
    NSMenu *view = [self menu:@"View" in:bar];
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
        button.imagePosition = NSImageOnly;
    }
    button.bezelStyle = NSBezelStyleRounded;
    button.toolTip = name;
    [button setAccessibilityLabel:name];
    return button;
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
    self.editButton = [self button:@"Edit Source" icon:nil action:@selector(toggleEdit:)];
    self.saveButton = [self button:@"Save" icon:nil action:@selector(save:)];
    self.pinButton = [self button:@"Keep on Top" icon:@"pin" action:@selector(pin:)];
    [self.pinButton setButtonType:NSButtonTypePushOnPushOff];
    NSButton *new = [ self button : @"New Note" icon : @"plus" action : @selector(newNote:) ];
    new.hidden = [ self.config[@"reader"] boolValue ];
    NSView *spacer = [NSView new];
    [spacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *tools = [NSStackView stackViewWithViews:@[
        new, [ self button : @"Open Note" icon : @"folder" action : @selector(choose:) ], self.editButton,
        self.saveButton, spacer, self.pinButton,
        [ self button : @"Switch Theme" icon : @"circle.lefthalf.filled" action : @selector(theme:) ]
    ]];
    tools.spacing = 5;
    self.scroll = [RNText scrollableTextView];
    self.text = (RNText *)self.scroll.documentView;
    self.text.delegate = self;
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
    for (NSView *v in @[ tools, self.scroll, self.status ]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:v];
    }
    [NSLayoutConstraint activateConstraints:@[
        [tools.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:10],
        [tools.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-10],
        [tools.topAnchor constraintEqualToAnchor:root.topAnchor constant:7],
        [self.scroll.topAnchor constraintEqualToAnchor:tools.bottomAnchor constant:8],
        [self.scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [self.scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [self.status.topAnchor constraintEqualToAnchor:self.scroll.bottomAnchor constant:6],
        [self.status.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:14],
        [self.status.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-12],
        [self.status.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-7]
    ]];
    [self applyTheme];
    [self show:[self checked:@{@"cmd" : @"view"}] reset:YES];
    [self.window makeKeyAndOrderFront:nil];
    [NSRunningApplication.currentApplication activateWithOptions:0];
    NSString *initial = self.pendingFile ?: self.config[@"initial"];
    self.pendingFile = nil;
    if ([initial isKindOfClass:NSString.class] && ![initial isEqual:self.view[@"path"]])
        [self openPath:initial];
    else if ([self.config[@"sourceMode"] boolValue] && [self hasFile])
        [self toggleEdit:nil];
    if ([self.config[@"capture"] isKindOfClass:NSString.class])
        [self performSelector:@selector(smokeCapture) withObject:nil afterDelay:0.6];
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
    if (!view) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkpoint) object:nil];
    self.scheduled = NO;
    self.editing = NO;
    self.pendingInput = NO;
    self.view = view;
    self.text.editable = NO;
    self.text.allowsUndo = NO;
    [self.text.undoManager removeAllActions];
    BOOL file = [self hasFile], reader = [self.config[@"reader"] boolValue],
         dirty = [view[@"dirty"] boolValue];
    NSString *path = file ? view[@"path"] : nil;
    NSPoint origin = reset ? NSZeroPoint : self.scroll.contentView.bounds.origin;
    self.window.title = file ? path.lastPathComponent : @"Rusty Note";
    self.window.representedURL = file ? [NSURL fileURLWithPath:path] : nil;
    self.window.documentEdited = dirty;
    self.editButton.title = @"Edit Source";
    self.editButton.toolTip = @"Edit the full Markdown source";
    [self.editButton setAccessibilityLabel:@"Edit Source"];
    self.editButton.hidden = reader;
    self.editButton.enabled = file;
    self.saveButton.hidden = reader;
    self.saveButton.enabled = dirty;
    if (file && [view[@"blocks"] count]) {
        [self.text.textStorage
            setAttributedString:RNPreview(view[@"blocks"], self.window.representedURL, self.colors,
                                          [self.config[@"zoom"] doubleValue])];
    } else {
        NSString *empty = !file ? @"Open a Markdown note to start." : @"This note is empty.";
        [self.text.textStorage
            setAttributedString:[[NSAttributedString alloc]
                                    initWithString:empty
                                        attributes:@{
                                            NSFontAttributeName : [NSFont systemFontOfSize:16],
                                            NSForegroundColorAttributeName : self.colors[@"muted"]
                                        }]];
    }
    [self.text scrollPoint:origin];
    [self.window makeFirstResponder:self.text];
    [self message:dirty    ? @"Draft · Save to update the original"
                  : reader ? @"Read-only"
                  : file   ? @"Double-click a text block to edit"
                           : @"⌘O  Open     ⌘N  New note"
            error:NO];
    if (view[@"warning"]) [self message:view[@"warning"] error:YES];
}
- (void)beginBlock:(NSNumber *)index at:(NSRange)range {
    NSDictionary *input = [self checked:@{@"cmd" : @"begin", @"block" : index ?: NSNull.null}];
    if (!input) return;
    NSString *source = input[@"text"];
    self.newline = input[@"newline"];
    // A rendered block ends in a synthetic paragraph separator, outside its editable body.
    if (index && range.length && [self.text.string characterAtIndex:NSMaxRange(range) - 1] == '\n')
        range.length--;
    self.start = range.location;
    self.tail = self.text.string.length - NSMaxRange(range);
    NSDictionary *attrs = @{
        NSFontAttributeName : [NSFont monospacedSystemFontOfSize:14 * [self.config[@"zoom"] doubleValue]
                                                          weight:NSFontWeightRegular],
        NSForegroundColorAttributeName : self.colors[@"ink"],
        NSBackgroundColorAttributeName : self.colors[@"panel"]
    };
    [self.text.textStorage replaceCharactersInRange:range
                               withAttributedString:[[NSAttributedString alloc] initWithString:source
                                                                                    attributes:attrs]];
    self.editing = YES;
    self.text.editable = YES;
    self.text.allowsUndo = YES;
    [self.text.undoManager removeAllActions];
    self.text.selectedRange = NSMakeRange(self.start, 0);
    self.text.typingAttributes = attrs;
    [self.text scrollRangeToVisible:self.text.selectedRange];
    [self.window makeFirstResponder:self.text];
    self.editButton.title = @"Preview";
    self.editButton.toolTip = @"Finish editing and preview the note";
    [self.editButton setAccessibilityLabel:@"Preview"];
    [self message:index ? @"Editing block Markdown · Esc for preview"
                        : @"Editing Markdown source · Esc for preview"
            error:NO];
}
- (void)toggleEdit:(id)sender {
    if (self.editing)
        [self finish:sender];
    else
        [self beginBlock:nil at:NSMakeRange(0, self.text.string.length)];
}
- (NSRange)editableRange {
    return NSMakeRange(self.start, self.text.string.length - self.start - self.tail);
}
- (BOOL)textView:(NSTextView *)view
    shouldChangeTextInRange:(NSRange)range
          replacementString:(NSString *)replacement {
    if (!self.editing || range.location == NSNotFound || range.location < self.start ||
        NSMaxRange(range) > NSMaxRange(self.editableRange))
        return NO;
    if (replacement && [self.newline isEqual:@"\r\n"] && [replacement containsString:@"\n"]) {
        NSString *normal = [[replacement stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]
            stringByReplacingOccurrencesOfString:@"\n"
                                      withString:@"\r\n"];
        if (![normal isEqual:replacement]) {
            [view insertText:normal replacementRange:range];
            return NO;
        }
    }
    return YES;
}
- (void)textDidChange:(NSNotification *)note {
    if (!self.editing) return;
    self.pendingInput = YES;
    self.window.documentEdited = YES;
    self.saveButton.enabled = YES;
    if (!self.scheduled) {
        self.scheduled = YES;
        [self performSelector:@selector(checkpoint) withObject:nil afterDelay:0.5];
    }
}
- (BOOL)syncInput {
    if (self.text.hasMarkedText) {
        [self message:@"Finish text composition before saving" error:YES];
        return NO;
    }
    if (!self.pendingInput) return YES;
    if (self.start + self.tail > self.text.string.length) {
        [self message:@"Block boundaries changed. Copy your edits before reloading." error:YES];
        return NO;
    }
    NSDictionary *r = [self
        request:@{@"cmd" : @"update", @"text" : [self.text.string substringWithRange:self.editableRange]}];
    if (r[@"error"]) {
        [self message:r[@"error"] error:YES];
        return NO;
    }
    self.pendingInput = NO;
    self.window.documentEdited = [r[@"dirty"] boolValue];
    self.saveButton.enabled = self.window.documentEdited;
    [self message:self.window.documentEdited ? @"Draft · Save to update the original" : @"No unsaved changes"
            error:NO];
    return YES;
}
- (void)checkpoint {
    self.scheduled = NO;
    [self syncInput];
}
- (void)finish:(id)sender {
    if ([self syncInput]) [self show:[self checked:@{@"cmd" : @"view"}] reset:NO];
}
- (BOOL)commitNote {
    if (![self syncInput]) {
        alert(@"Could not save", self.status.stringValue);
        return NO;
    }
    NSDictionary *r = [self checked:@{@"cmd" : @"save"}];
    if (!r) return NO;
    [self show:[self checked:@{@"cmd" : @"view"}] reset:NO];
    if ([r[@"warning"] isKindOfClass:NSString.class]) alert(@"Recovery warning", r[@"warning"]);
    return YES;
}
- (void)save:(id)sender {
    [self commitNote];
}
- (BOOL)mayLeave {
    if (!self.window.documentEdited && !self.pendingInput && !self.text.hasMarkedText) return YES;
    NSAlert *a = [NSAlert new];
    a.messageText = @"Save changes to this note?";
    a.informativeText = @"The original Markdown file has not been updated.";
    [a addButtonWithTitle:@"Save"];
    [a addButtonWithTitle:@"Cancel"].keyEquivalent = @"\e";
    [a addButtonWithTitle:@"Discard"];
    NSModalResponse answer = [a runModal];
    return answer == NSAlertThirdButtonReturn || (answer == NSAlertFirstButtonReturn && [self commitNote]);
}
- (BOOL)openPath:(NSString *)path {
    if (![self mayLeave]) return NO;
    NSDictionary *v = [self checked:@{@"cmd" : @"open", @"path" : path}];
    if (!v) return NO;
    [self show:v reset:YES];
    if ([self.config[@"sourceMode"] boolValue]) [self toggleEdit:nil];
    return YES;
}
- (void)choose:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"md"] ];
    if ([panel runModal] == NSModalResponseOK) [self openPath:panel.URL.path];
}
- (void)newNote:(id)sender {
    if (![self mayLeave]) return;
    NSDictionary *v = [self checked:@{@"cmd" : @"new"}];
    if (v) {
        [self show:v reset:YES];
        [self toggleEdit:nil];
        self.text.selectedRange = NSMakeRange(self.text.string.length, 0);
    }
}
- (void)reload:(id)sender {
    if ([self hasFile]) [self openPath:self.view[@"path"]];
}
- (BOOL)closeNote {
    if (self.closed) return YES;
    if (![self mayLeave]) return NO;
    NSSize size = self.window.contentView.bounds.size;
    self.closed =
        [self checked:@{@"cmd" : @"close", @"width" : @((int)size.width), @"height" : @((int)size.height)}] !=
        nil;
    if (self.closed) [NSObject cancelPreviousPerformRequestsWithTarget:self];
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
    NSRange r = self.text.selectedRange;
    if (!self.editing || !r.length || r.location < self.start ||
        NSMaxRange(r) > NSMaxRange(self.editableRange))
        return;
    NSString *delimiter = item.tag ? @"*" : @"**";
    [self.text insertText:[NSString stringWithFormat:@"%@%@%@", delimiter,
                                                     [self.text.string substringWithRange:r], delimiter]
         replacementRange:r];
}
- (BOOL)textView:(NSTextView *)view clickedOnLink:(id)link atIndex:(NSUInteger)i {
    if (self.editing || ![link isKindOfClass:NSURL.class]) return YES;
    NSURL *url = link;
    if ([url.scheme isEqual:@"rustynote-task"]) {
        NSNumber *block = [view.textStorage attribute:RNBlockIndexAttribute atIndex:i effectiveRange:NULL];
        if (block && ![self.config[@"reader"] boolValue])
            [self show:[self checked:@{@"cmd" : @"task", @"block" : block}] reset:NO];
    } else if ([@[ @"https", @"http", @"mailto" ] containsObject:url.scheme.lowercaseString])
        [[NSWorkspace sharedWorkspace] openURL:url];
    return YES;
}
- (void)preferencesLight:(BOOL)light pinned:(BOOL)pinned zoom:(double)zoom {
    // Do not destroy native input/undo merely to change the floating level.
    BOOL redraw = light != [self.config[@"light"] boolValue] || zoom != [self.config[@"zoom"] doubleValue];
    if (redraw && ![self syncInput]) return;
    NSDictionary *c = [self
        checked:@{@"cmd" : @"preferences", @"light" : @(light), @"pinned" : @(pinned), @"zoom" : @(zoom)}];
    if (c) {
        self.config = c;
        [self applyTheme];
        if (redraw) [self show:[self checked:@{@"cmd" : @"view"}] reset:NO];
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
    if (a == @selector(newNote:)) return writable;
    if (a == @selector(save:)) return writable && self.window.documentEdited;
    if (a == @selector(toggleEdit:) || a == @selector(history:)) return writable && [self hasFile];
    if (a == @selector(mark:)) return self.editing && self.text.selectedRange.length > 0;
    if (a == @selector(reload:)) return [self hasFile];
    if (a == @selector(pin:)) item.state = self.pinButton.state;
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
