// Test-only object linked into a separate copy of the real Rust/AppKit launcher.
// Uses AppKit controls and NSTextInputClient, not Accessibility or a physical IME.
#import "NoteText.h"
#import <AppKit/AppKit.h>

static NSString *run;
static NSWindow *window;
static RNText *text;
static NSOutlineView *treeView;

static void require(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "AppKit workflow: %s\n", message.UTF8String);
        exit(1);
    }
}
static void later(double seconds, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), block);
}
static void until(BOOL (^condition)(void), dispatch_block_t next, int remaining, NSString *failure) {
    if (condition()) {
        next();
        return;
    }
    require(remaining > 0, failure);
    later(0.03, ^{
        until(condition, next, remaining - 1, failure);
    });
}
static id findView(NSView *view, Class type) {
    if ([view isKindOfClass:type])
        return view;
    for (NSView *child in view.subviews) {
        id match = findView(child, type);
        if (match)
            return match;
    }
    return nil;
}
static NSEvent *key(NSWindow *w, NSString *chars, NSEventModifierFlags flags, unsigned short code) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:flags
                           timestamp:0
                        windowNumber:w.windowNumber
                             context:nil
                          characters:chars
         charactersIgnoringModifiers:chars
                           isARepeat:NO
                             keyCode:code];
}
static void shortcut(NSString *chars, NSEventModifierFlags flags, unsigned short code) {
    require([NSApp.mainMenu performKeyEquivalent:key(window, chars, flags, code)],
            [NSString stringWithFormat:@"unhandled shortcut %@ (flags %lu)", chars, (unsigned long)flags]);
}
static void capture(NSWindow *w, NSString *name) {
    [w displayIfNeeded];
    NSView *frame = w.contentView.superview;
    NSBitmapImageRep *rep = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
    [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:rep];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    require([png writeToFile:[run stringByAppendingPathComponent:name]
                     options:NSDataWritingWithoutOverwriting
                       error:NULL],
            @"window capture failed");
}
static void edit(void) {
    NSURL *path = window.representedURL;
    NSData *original = [NSData dataWithContentsOfURL:path];
    require([path.lastPathComponent.precomposedStringWithCanonicalMapping isEqual:@"회의록.md"],
            @"wrong note opened");
    shortcut(@"e", NSEventModifierFlagCommand, 14);
    require(text.styledInput && text.editable, @"⌘E did not enter a projected block");
    NSRange word = [text.string rangeOfString:@"한글"];
    require(word.location != NSNotFound, @"missing Korean fixture text");
    NSRange caret = NSMakeRange(word.location + 1, 0), implicit = NSMakeRange(NSNotFound, 0);
    NSDictionary *untouched = text.updateCommand;
    text.selectedRange = caret;
    [text setMarkedText:@"ㅎ" selectedRange:NSMakeRange(1, 0) replacementRange:implicit];
    require(text.composing && text.updateCommand == nil, @"marked text escaped TextKit");
    later(0.65, ^{
        NSString *drafts = [run stringByAppendingPathComponent:@"inline-drafts"];
        require(![NSFileManager.defaultManager fileExistsAtPath:drafts], @"marked input wrote a draft");
        [text insertText:@"" replacementRange:implicit];
        require(!text.composing, @"native cancellation did not settle");
        require([text.updateCommand isEqual:untouched], @"canceled composition changed text or emphasis");
        shortcut(@"\r", NSEventModifierFlagCommand, 36);
        require(!text.editable, @"⌘Return did not finish the canceled edit");
        require(!window.documentEdited, @"unchanged composition dirtied the note");
        require(![NSFileManager.defaultManager fileExistsAtPath:drafts], @"unchanged composition wrote a draft");
        shortcut(@"e", NSEventModifierFlagCommand, 14);
        text.selectedRange = caret;
        [text setMarkedText:@"ㅅ" selectedRange:NSMakeRange(1, 0) replacementRange:implicit];
        [text setMarkedText:@"새" selectedRange:NSMakeRange(1, 0) replacementRange:implicit];
        [text insertText:@"새" replacementRange:implicit];
        require(!text.composing && [text.string containsString:@"한새글"], @"composition commit lost text");
        capture(window, @"workflow-edit.png");
        shortcut([NSString stringWithFormat:@"%C", (unichar)NSDownArrowFunctionKey],
                 NSEventModifierFlagOption, 125);
        require([[text.string substringWithRange:text.inputRange] isEqual:@"다음 단계"],
                @"⌥↓ did not skip the fenced block/task prefix");
        shortcut([NSString stringWithFormat:@"%C", (unichar)NSUpArrowFunctionKey], NSEventModifierFlagOption,
                 126);
        require([[text.string substringWithRange:text.inputRange] containsString:@"한새글"],
                @"⌥↑ lost the edited block");
        shortcut(@"\r", NSEventModifierFlagCommand, 36);
        require(!text.editable && window.documentEdited &&
                    [original isEqual:[NSData dataWithContentsOfURL:path]],
                @"preview lost the draft or saved the original");
        shortcut(@"s", NSEventModifierFlagCommand, 1);
        NSData *saved = [NSData dataWithContentsOfURL:path];
        NSString *source = [[NSString alloc] initWithData:saved encoding:NSUTF8StringEncoding];
        require(!window.documentEdited &&
                    ([source containsString:@"**한새글**"] || [source containsString:@"__한새글__"]),
                @"saved Korean text lost insertion-point bold");
        require([original isEqual:[NSData dataWithContentsOfURL:[path URLByAppendingPathExtension:@"bak"]]],
                @"backup mismatch");
        const unsigned char bom[] = {0xef, 0xbb, 0xbf};
        require(saved.length >= 3 && memcmp(saved.bytes, bom, 3) == 0, @"BOM lost");
        NSString *before = [[NSString alloc] initWithData:original encoding:NSUTF8StringEncoding];
        require([source hasSuffix:[before substringFromIndex:[before rangeOfString:@"\r\n\r\n"].location]],
                @"unedited blocks or CRLF changed");
        puts("AppKit workflow passed: outline, Quick Open, marked/canceled/committed Korean, block "
             "navigation, explicit Save/backup");
        [NSApp terminate:nil];
    });
}
static void quickOpen(BOOL cancel) {
    shortcut(@"p", NSEventModifierFlagCommand, 35);
    NSWindow *sheet = window.attachedSheet;
    require(sheet != nil, @"no Quick Open sheet");
    NSSearchField *search = findView(sheet.contentView, NSSearchField.class);
    [sheet makeFirstResponder:search];
    NSTextView *editor = (NSTextView *)sheet.firstResponder;
    require([editor isKindOfClass:NSTextView.class] && editor.fieldEditor,
            @"search field has no native editor");
    [editor insertText:@"ㅎㅇㄹ" replacementRange:NSMakeRange(NSNotFound, 0)];
    NSTableView *results = findView(sheet.contentView, NSTableView.class);
    require(results.numberOfRows == 1 && results.selectedRow == 0,
            @"initials did not match the collapsed note");
    if (cancel) {
        require([sheet performKeyEquivalent:key(sheet, @"\033", 0, 53)], @"Escape did not cancel Quick Open");
        until(
            ^BOOL {
                return !window.attachedSheet && window.firstResponder == treeView;
            },
            ^{
                require([window.representedURL.lastPathComponent isEqual:@"Welcome.md"],
                        @"cancel switched the document");
                quickOpen(NO);
            },
            100, @"cancel did not restore tree focus");
    } else {
        capture(sheet, @"workflow-quick-open.png");
        [editor doCommandBySelector:@selector(insertNewline:)];
        until(
            ^BOOL {
                return !window.attachedSheet && window.firstResponder == text;
            },
            ^{
                edit();
            },
            100, @"Return did not open the result");
    }
}
static void start(void) {
    // A CLI-launched AppKit window need not be the foreground desktop window.
    for (NSWindow *candidate in NSApp.windows) {
        if ([candidate.representedURL.lastPathComponent isEqual:@"Welcome.md"]) {
            window = candidate;
            break;
        }
    }
    require([window.representedURL.lastPathComponent isEqual:@"Welcome.md"],
            @"test launcher did not open its fixture");
    treeView = findView(window.contentView, NSOutlineView.class);
    text = findView(window.contentView, RNText.class);
    require(treeView && text && treeView.numberOfRows == 2,
            @"outline should show a closed directory and the open note");
    [window makeFirstResponder:treeView];
    [treeView keyDown:key(window, [NSString stringWithFormat:@"%C", (unichar)NSUpArrowFunctionKey], 0, 126)];
    require(treeView.selectedRow == 0 && [window.representedURL.lastPathComponent isEqual:@"Welcome.md"],
            @"arrow changed the active note");
    NSMenu *file = [NSApp.mainMenu itemWithTitle:@"File"].submenu;
    [file update];
    require(![file itemWithTitle:@"Rename Current Note…"].enabled,
            @"rename allowed for a different selection");
    // A real filesystem event must refresh the outline without switching notes.
    NSURL *arrival =
        [[window.representedURL URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"Arrived.md"];
    require([[@"# Arrived\n" dataUsingEncoding:NSUTF8StringEncoding]
                writeToURL:arrival
                   options:NSDataWritingWithoutOverwriting
                     error:NULL],
            @"could not create test arrival");
    until(
        ^BOOL {
            return treeView.numberOfRows == 3;
        },
        ^{
            quickOpen(YES);
        },
        140, @"filesystem notification did not refresh visible entries");
}
__attribute__((constructor)) static void installWorkflow(void) {
    @autoreleasepool {
        run = NSProcessInfo.processInfo.environment[@"RN_WORKFLOW_RUN"];
        require(run.length && [run containsString:@"/target/macos-smoke/run."],
                @"fresh isolated smoke directory required");
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidFinishLaunchingNotification
                                                        object:nil
                                                         queue:nil
                                                    usingBlock:^(NSNotification *note) {
                                                        later(0.15, ^{
                                                            start();
                                                        });
                                                        later(18, ^{
                                                            require(NO, @"workflow timed out");
                                                        });
                                                    }];
    }
}
