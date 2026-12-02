#import "Navigation.h"
#import <CoreServices/CoreServices.h>

static NSScrollView *scrollTable(NSTableView *table) {
    NSScrollView *scroll = [NSScrollView new];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    table.autoresizingMask = NSViewWidthSizable;
    table.allowsMultipleSelection = NO;
    table.allowsColumnReordering = NO;
    table.rowSizeStyle = NSTableViewRowSizeStyleMedium;
    table.usesAutomaticRowHeights = NO;
    scroll.documentView = table;
    return scroll;
}

static NSTableCellView *labelCell(NSTableView *table, NSString *key, NSString *label, NSString *path) {
    NSTableCellView *cell = [table makeViewWithIdentifier:key owner:nil];
    if (!cell) {
        cell = [NSTableCellView new];
        cell.identifier = key;
        NSTextField *text = [NSTextField labelWithString:@""];
        text.lineBreakMode = NSLineBreakByTruncatingMiddle;
        text.translatesAutoresizingMaskIntoConstraints = NO;
        [cell addSubview:text];
        cell.textField = text;
        [NSLayoutConstraint activateConstraints:@[
            [text.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
            [text.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2],
            [text.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]
        ]];
    }
    cell.textField.stringValue = label;
    cell.toolTip = path;
    return cell;
}

// Text composition stays with the native field editor. The result list also accepts
// Return when it has focus (for example, after a single click on a result).
@interface RNResultsTable : NSTableView
@end
@implementation RNResultsTable
- (void)keyDown:(NSEvent *)event {
    NSString *key = event.charactersIgnoringModifiers;
    if ([key isEqual:@"\r"] || [key isEqual:@"\003"]) {
        [self sendAction:self.doubleAction to:self.target];
    } else {
        [super keyDown:event];
    }
}
@end

@interface RNQuickPanel : NSPanel
@end
@implementation RNQuickPanel
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    NSResponder *responder = self.firstResponder;
    BOOL composing = [responder conformsToProtocol:@protocol(NSTextInputClient)] &&
                     [(id<NSTextInputClient>)responder hasMarkedText];
    if (!composing && [event.charactersIgnoringModifiers isEqual:@"\033"]) {
        [self.windowController cancelOperation:self];
        return YES;
    }
    return [super performKeyEquivalent:event];
}
@end

@interface RNQuickOpen
    : NSWindowController <NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate>
@property(weak) id<RNNavigationDelegate> navigator;
@property(strong) NSSearchField *search;
@property(strong) NSTableView *results;
@property(strong) NSTextField *status;
@property(strong) NSButton *openButton;
@property(copy) NSArray<NSDictionary *> *matches;
@property(copy) NSString *choice;
@property BOOL ending;
@end

@implementation RNQuickOpen
- (void)presentIn:(NSWindow *)parent delegate:(id<RNNavigationDelegate>)delegate {
    NSDictionary *snapshot = [delegate request:@{@"cmd" : @"quick_start"}];
    if (snapshot[@"error"]) {
        [delegate message:snapshot[@"error"] error:YES];
        return;
    }
    self.navigator = delegate;
    NSResponder *previousFocus = parent.firstResponder;
    NSPanel *panel =
        [[RNQuickPanel alloc] initWithContentRect:NSMakeRect(0, 0, 510, 340)
                                        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
    panel.title = @"Quick Open";
    panel.contentMinSize = NSMakeSize(310, 230);
    panel.releasedWhenClosed = NO;
    panel.appearance = parent.effectiveAppearance;
    self.window = panel;
    NSView *content = panel.contentView;
    self.search = [NSSearchField new];
    self.search.delegate = self;
    self.search.placeholderString = @"Search by note name or path";
    [self.search setAccessibilityLabel:@"Search notes"];
    self.results = [RNResultsTable new];
    self.results.dataSource = self;
    self.results.delegate = self;
    self.results.target = self;
    self.results.doubleAction = @selector(accept:);
    [self.results setAccessibilityLabel:@"Matching notes"];
    for (NSString *title in @[ @"Note", @"Path" ]) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:title];
        column.title = title;
        column.width = [title isEqual:@"Note"] ? 174 : 295;
        column.minWidth = 64;
        column.editable = NO;
        [self.results addTableColumn:column];
    }
    NSScrollView *scroll = scrollTable(self.results);
    scroll.borderType = NSBezelBorder;
    self.status = [NSTextField labelWithString:@""];
    self.status.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    self.status.textColor = NSColor.secondaryLabelColor;
    self.status.lineBreakMode = NSLineBreakByTruncatingTail;
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancelOperation:)];
    self.openButton = [NSButton buttonWithTitle:@"Open" target:self action:@selector(accept:)];
    NSStackView *buttons = [NSStackView stackViewWithViews:@[ cancel, self.openButton ]];
    for (NSView *v in @[ self.search, scroll, self.status, buttons ]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:v];
    }
    [NSLayoutConstraint activateConstraints:@[
        [self.search.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:14],
        [self.search.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-14],
        [self.search.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
        [scroll.leadingAnchor constraintEqualToAnchor:self.search.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.search.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:self.search.bottomAnchor constant:8],
        [self.status.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:6],
        [self.status.leadingAnchor constraintEqualToAnchor:self.search.leadingAnchor],
        [self.status.trailingAnchor constraintEqualToAnchor:self.search.trailingAnchor],
        [buttons.topAnchor constraintEqualToAnchor:self.status.bottomAnchor constant:6],
        [buttons.trailingAnchor constraintEqualToAnchor:self.search.trailingAnchor],
        [buttons.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-10]
    ]];
    [self displaySnapshot:snapshot];
    panel.initialFirstResponder = self.search;
    [parent beginSheet:panel
        completionHandler:^(NSModalResponse response) {
            [panel orderOut:nil];
            [delegate request:@{@"cmd" : @"quick_end"}];
            if (response == NSModalResponseOK && self.choice && [delegate openPath:self.choice]) {
                [delegate focusDocument];
            } else if (!previousFocus || ![parent makeFirstResponder:previousFocus]) {
                [delegate focusDocument];
            }
        }];
    [panel makeFirstResponder:self.search];
}
- (void)displaySnapshot:(NSDictionary *)reply {
    // Never leave a selectable result from an earlier query after a filter failure.
    self.matches = reply[@"matches"] ?: @[];
    [self.results reloadData];
    NSUInteger count = self.matches.count;
    NSString *text = count ? [NSString stringWithFormat:@"%lu %@ shown", (unsigned long)count,
                                                        count == 1 ? @"note" : @"notes"]
                           : @"No matching notes";
    if ([reply[@"incomplete"] boolValue])
        text = [text stringByAppendingString:@" · Partial catalog"];
    self.status.stringValue = reply[@"error"] ?: text;
    self.status.toolTip = self.status.stringValue;
    self.openButton.enabled = count != 0;
    if (count) {
        [self.results selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        [self.results scrollRowToVisible:0];
    }
}
- (void)controlTextDidChange:(NSNotification *)notification {
    if (self.ending)
        return;
    [self displaySnapshot:[self.navigator
                              request:@{@"cmd" : @"quick_filter", @"query" : self.search.stringValue}]];
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)editor doCommandBySelector:(SEL)command {
    if (editor.hasMarkedText)
        return NO;
    if (command == @selector(moveDown:) || command == @selector(moveUp:)) {
        NSInteger count = self.results.numberOfRows;
        if (count) {
            NSInteger row = self.results.selectedRow + (command == @selector(moveDown:) ? 1 : -1);
            row = MAX(0, MIN(row, count - 1));
            [self.results selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row]
                      byExtendingSelection:NO];
            [self.results scrollRowToVisible:row];
        }
    } else if (command == @selector(insertNewline:)) {
        [self accept:control];
    } else if (command == @selector(cancelOperation:)) {
        [self cancelOperation:control];
    } else {
        return NO;
    }
    return YES;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return (NSInteger)self.matches.count;
}
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSDictionary *match = self.matches[(NSUInteger)row];
    NSString *label =
        [column.identifier isEqual:@"Note"] ? [match[@"path"] lastPathComponent] : match[@"label"];
    return labelCell(table, column.identifier, label, match[@"path"]);
}
- (void)tableViewSelectionDidChange:(NSNotification *)note {
    self.openButton.enabled = self.results.selectedRow >= 0;
}
- (void)accept:(id)sender {
    NSInteger row = self.results.selectedRow;
    if (self.ending || row < 0 || row >= (NSInteger)self.matches.count)
        return;
    self.ending = YES;
    self.choice = self.matches[(NSUInteger)row][@"path"];
    [self.window.sheetParent endSheet:self.window returnCode:NSModalResponseOK];
}
- (void)cancelOperation:(id)sender {
    if (self.ending)
        return;
    self.ending = YES;
    [self.window.sheetParent endSheet:self.window returnCode:NSModalResponseCancel];
}
@end

@class RNOutline;
@interface RNNavigation () <NSOutlineViewDataSource, NSOutlineViewDelegate>
@property(weak) id<RNNavigationDelegate> delegate;
@property(nonatomic, strong) NSView *view;
@property(strong) RNOutline *outline;
@property(strong) NSTextField *workspace, *problem;
@property(copy) NSString *root, *active;
@property(copy) NSArray<NSDictionary *> *entries;
@property(strong) NSDictionary<NSString *, NSDictionary *> *byPath;
@property(strong) NSDictionary<NSString *, NSArray<NSString *> *> *children;
@property(strong) NSSet<NSString *> *listedDirectories;
@property BOOL applying, refreshQueued;
- (void)activatePath:(NSString *)path;
- (void)scheduleRefresh;
@end

@interface RNOutline : NSOutlineView
@property(weak) RNNavigation *navigation;
@property(copy) NSString *pressedPath;
@end
@implementation RNOutline
- (void)mouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger row = [self rowAtPoint:p];
    self.pressedPath =
        row >= 0 && !NSPointInRect(p, [self frameOfOutlineCellAtRow:row]) ? [self itemAtRow:row] : nil;
    [super mouseDown:event];
}
- (void)keyDown:(NSEvent *)event {
    self.pressedPath = nil;
    NSString *key = event.charactersIgnoringModifiers;
    if (event.modifierFlags &
        (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption)) {
        [super keyDown:event];
    } else if ([key isEqual:@"\t"] || [key isEqual:@"\031"] || [key isEqual:@"\033"]) {
        [self.navigation.delegate focusDocument];
    } else if ([key isEqual:@" "] || [key isEqual:@"\r"] || [key isEqual:@"\003"]) {
        if (!event.isARepeat)
            [self.navigation activatePath:self.navigation.selectedPath];
    } else {
        [super keyDown:event];
    }
}
@end

static void directoryEvents(ConstFSEventStreamRef stream, void *info, size_t count, void *eventPaths,
                            const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[]) {
    RNNavigation *navigation = (__bridge RNNavigation *)info;
    NSArray<NSString *> *paths = (__bridge NSArray *)eventPaths;
    for (size_t i = 0; i < count; ++i) {
        NSString *path = paths[i];
        if ((flags[i] & (kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)) ||
            [navigation.listedDirectories containsObject:path] ||
            [navigation.listedDirectories containsObject:path.stringByDeletingLastPathComponent]) {
            [navigation scheduleRefresh];
            return;
        }
    }
}

@implementation RNNavigation {
    FSEventStreamRef _stream;
}
- (instancetype)initWithDelegate:(id<RNNavigationDelegate>)delegate {
    if (!(self = [super init]))
        return nil;
    _delegate = delegate;
    _view = [NSView new];
    _workspace = [NSTextField labelWithString:@"Workspace"];
    _workspace.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
    _workspace.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [_workspace setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSButton *choose = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"folder"
                                                           accessibilityDescription:nil]
                                          target:delegate
                                          action:@selector(chooseWorkspace:)];
    choose.toolTip = @"Choose Workspace Folder…";
    [choose setAccessibilityLabel:@"Choose workspace folder"];
    NSStackView *header = [NSStackView stackViewWithViews:@[ _workspace, choose ]];
    _outline = [RNOutline new];
    _outline.navigation = self;
    _outline.headerView = nil;
    _outline.indentationPerLevel = 12;
    _outline.style = NSTableViewStylePlain;
    _outline.focusRingType = NSFocusRingTypeDefault;
    _outline.backgroundColor = NSColor.clearColor;
    [_outline setAccessibilityLabel:@"Workspace notes"];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"Workspace note"];
    column.editable = NO;
    column.minWidth = 12;
    [_outline addTableColumn:column];
    _outline.outlineTableColumn = column;
    _outline.dataSource = self;
    _outline.delegate = self;
    _outline.target = self;
    _outline.action = @selector(clicked:);
    NSScrollView *scroll = scrollTable(_outline);
    scroll.drawsBackground = NO;
    _problem = [NSTextField wrappingLabelWithString:@""];
    _problem.textColor = NSColor.secondaryLabelColor;
    _problem.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    _problem.maximumNumberOfLines = 3;
    _problem.hidden = YES;
    NSStackView *banner = [NSStackView stackViewWithViews:@[ header, _problem ]];
    banner.orientation = NSUserInterfaceLayoutOrientationVertical;
    banner.alignment = NSLayoutAttributeLeading;
    for (NSView *v in @[ banner, scroll ]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [_view addSubview:v];
    }
    [NSLayoutConstraint activateConstraints:@[
        [banner.topAnchor constraintEqualToAnchor:_view.topAnchor constant:5],
        [banner.leadingAnchor constraintEqualToAnchor:_view.leadingAnchor constant:8],
        [banner.trailingAnchor constraintEqualToAnchor:_view.trailingAnchor constant:-6],
        [header.widthAnchor constraintEqualToAnchor:banner.widthAnchor],
        [_problem.widthAnchor constraintLessThanOrEqualToAnchor:banner.widthAnchor],
        [scroll.topAnchor constraintEqualToAnchor:banner.bottomAnchor constant:4],
        [scroll.leadingAnchor constraintEqualToAnchor:_view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:_view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:_view.bottomAnchor]
    ]];
    return self;
}
- (void)stopWatching {
    if (!_stream)
        return;
    FSEventStreamStop(_stream);
    FSEventStreamInvalidate(_stream);
    FSEventStreamRelease(_stream);
    _stream = NULL;
}
- (void)dealloc {
    [self stopWatching];
}
- (void)watchRoot {
    [self stopWatching];
    FSEventStreamContext context = {0, (__bridge void *)self, NULL, NULL, NULL};
    _stream = FSEventStreamCreate(NULL, directoryEvents, &context, (__bridge CFArrayRef) @[ self.root ],
                                  kFSEventStreamEventIdSinceNow, 0.15,
                                  kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents |
                                      kFSEventStreamCreateFlagWatchRoot);
    if (_stream) {
        FSEventStreamSetDispatchQueue(_stream, dispatch_get_main_queue());
        if (FSEventStreamStart(_stream)) {
            // Close the race between Rust's initial directory scan and stream registration.
            [self scheduleRefresh];
            return;
        }
        FSEventStreamInvalidate(_stream);
        FSEventStreamRelease(_stream);
        _stream = NULL;
    }
    [self showProblem:@"Workspace change notifications are unavailable."];
}
- (void)scheduleRefresh {
    if (self.refreshQueued)
        return;
    self.refreshQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.refreshQueued = NO;
        [self refreshForPath:self.active];
    });
}
- (void)showProblem:(NSString *)message {
    if ([self.problem.stringValue isEqualToString:message ?: @""])
        return;
    self.problem.stringValue = message ?: @"";
    self.problem.toolTip = message;
    self.problem.hidden = !message.length;
}
- (NSString *)selectedPath {
    NSInteger row = self.outline.selectedRow;
    return row < 0 ? nil : [self.outline itemAtRow:row];
}
- (void)refreshForPath:(NSString *)activePath {
    [self applyTree:[self.delegate request:@{@"cmd" : @"tree"}] active:activePath];
}
- (void)applyTree:(NSDictionary *)snapshot active:(NSString *)active {
    BOOL reveal = active != self.active && ![active isEqualToString:self.active];
    NSString *previous = self.active;
    self.active = active;
    NSArray *entries = snapshot[@"entries"];
    NSString *root = snapshot[@"root"];
    BOOL valid = entries && root && !snapshot[@"error"];
    BOOL newRoot = valid && ![self.root isEqual:root];
    [self showProblem:valid ? nil : (snapshot[@"error"] ?: @"Could not read the workspace.")];
    if (valid && (newRoot || ![entries isEqualToArray:self.entries])) {
        NSRect visible = self.outline.visibleRect;
        NSRange visibleRows = [self.outline rowsInRect:visible];
        NSInteger top = visibleRows.length ? (NSInteger)visibleRows.location : -1;
        NSString *anchor = top >= 0 ? [self.outline itemAtRow:top] : nil;
        CGFloat offset = top >= 0 ? NSMinY(visible) - NSMinY([self.outline rectOfRow:top]) : 0;
        NSString *selected = self.selectedPath;
        NSMutableDictionary *byPath = [NSMutableDictionary dictionaryWithCapacity:entries.count];
        NSMutableDictionary<NSString *, NSMutableArray *> *children = [NSMutableDictionary new];
        NSMutableSet *directories = [NSMutableSet setWithObject:root];
        for (NSDictionary *entry in entries) {
            NSString *path = entry[@"path"];
            // NSOutlineView identifies items by object identity, not just their label or row.
            NSDictionary *prior = self.byPath[path];
            NSString *item = prior[@"path"] ?: path;
            if (!prior)
                byPath[item] = entry;
            else if ([prior[@"directory"] isEqual:entry[@"directory"]] &&
                     [prior[@"expanded"] isEqual:entry[@"expanded"]])
                byPath[item] = prior;
            else
                byPath[item] =
                    @{@"path" : item, @"directory" : entry[@"directory"], @"expanded" : entry[@"expanded"]};
            NSString *parent = path.stringByDeletingLastPathComponent;
            NSMutableArray *siblings = children[parent];
            if (!siblings)
                children[parent] = siblings = [NSMutableArray new];
            [siblings addObject:item];
            if ([entry[@"expanded"] boolValue])
                [directories addObject:item];
        }
        self.applying = YES;
        self.byPath = byPath;
        self.children = children;
        self.listedDirectories = directories;
        self.entries = entries;
        self.root = root;
        if (newRoot) {
            self.workspace.stringValue = root.lastPathComponent.length ? root.lastPathComponent : root;
            self.workspace.toolTip = root;
            [self.workspace setAccessibilityLabel:[@"Workspace: " stringByAppendingString:root]];
        }
        [self.outline reloadData];
        // Parents precede their children in the Rust snapshot, including empty expanded folders.
        for (NSDictionary *entry in entries) {
            if (![entry[@"directory"] boolValue])
                continue;
            NSString *item = byPath[entry[@"path"]][@"path"];
            BOOL expanded = [entry[@"expanded"] boolValue];
            if (expanded == [self.outline isItemExpanded:item])
                continue;
            if (expanded)
                [self.outline expandItem:item];
            else
                [self.outline collapseItem:item];
        }
        NSString *survivor = selected ? byPath[selected][@"path"] : nil;
        NSInteger row = survivor ? [self.outline rowForItem:survivor] : -1;
        if (row >= 0)
            [self.outline selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row]
                      byExtendingSelection:NO];
        else
            [self.outline deselectAll:nil];
        NSString *topItem = anchor ? byPath[anchor][@"path"] : nil;
        NSInteger newTop = topItem ? [self.outline rowForItem:topItem] : -1;
        if (newTop >= 0)
            visible.origin.y = NSMinY([self.outline rectOfRow:newTop]) + offset;
        [self.outline scrollPoint:newRoot ? NSZeroPoint : visible.origin];
        self.applying = NO;
    } else if (reveal) {
        NSMutableIndexSet *rows = [NSMutableIndexSet new];
        for (NSString *path in @[ previous ?: @"", active ?: @"" ]) {
            NSString *item = self.byPath[path][@"path"];
            NSInteger row = item ? [self.outline rowForItem:item] : -1;
            if (row >= 0)
                [rows addIndex:(NSUInteger)row];
        }
        if (rows.count)
            [self.outline reloadDataForRowIndexes:rows columnIndexes:[NSIndexSet indexSetWithIndex:0]];
    }
    if (reveal && active) {
        NSString *item = self.byPath[active][@"path"];
        NSInteger row = item ? [self.outline rowForItem:item] : -1;
        if (row >= 0) {
            [self.outline selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row]
                      byExtendingSelection:NO];
            [self.outline scrollRowToVisible:row];
        }
    }
    if (valid && (newRoot || !_stream))
        [self watchRoot];
}
- (NSInteger)outlineView:(NSOutlineView *)outline numberOfChildrenOfItem:(id)item {
    return self.root ? (NSInteger)self.children[item ?: self.root].count : 0;
}
- (id)outlineView:(NSOutlineView *)outline child:(NSInteger)index ofItem:(id)item {
    return self.children[item ?: self.root][(NSUInteger)index];
}
- (BOOL)outlineView:(NSOutlineView *)outline isItemExpandable:(id)item {
    return [self.byPath[item][@"directory"] boolValue];
}
- (NSView *)outlineView:(NSOutlineView *)outline
     viewForTableColumn:(NSTableColumn *)column
                   item:(NSString *)path {
    NSTableCellView *cell = labelCell(outline, column.identifier, path.lastPathComponent, path);
    BOOL current = [path isEqual:self.active];
    cell.textField.font = [NSFont systemFontOfSize:NSFont.systemFontSize
                                            weight:current ? NSFontWeightBold : NSFontWeightRegular];
    [cell.textField
        setAccessibilityLabel:current ? [@"Current note: " stringByAppendingString:path.lastPathComponent]
                                      : path.lastPathComponent];
    return cell;
}
- (void)deferExpansion:(BOOL)expanded path:(NSString *)path {
    NSString *root = self.root;
    // Veto the native gesture for now. Never replace an outline's data inside its
    // disclosure callback; revalidate the requested direction and source path afterward.
    dispatch_async(dispatch_get_main_queue(), ^{
        NSDictionary *item = self.byPath[path];
        if (![self.root isEqual:root] || ![item[@"directory"] boolValue] ||
            [item[@"expanded"] boolValue] == expanded)
            return;
        NSDictionary *reply = [self.delegate request:@{@"cmd" : @"toggle_folder", @"path" : path}];
        [self applyTree:reply active:self.active];
    });
}
- (BOOL)outlineView:(NSOutlineView *)outline shouldExpandItem:(NSString *)item {
    if (!self.applying)
        [self deferExpansion:YES path:item];
    return self.applying;
}
- (BOOL)outlineView:(NSOutlineView *)outline shouldCollapseItem:(NSString *)item {
    if (!self.applying)
        [self deferExpansion:NO path:item];
    return self.applying;
}
- (void)clicked:(RNOutline *)outline {
    NSString *pressed = outline.pressedPath;
    outline.pressedPath = nil;
    if (outline.clickedRow >= 0 && [pressed isEqual:[outline itemAtRow:outline.clickedRow]] &&
        [pressed isEqual:self.selectedPath])
        [self activatePath:pressed];
}
- (void)activatePath:(NSString *)path {
    NSDictionary *item = path ? self.byPath[path] : nil;
    if (!item)
        return;
    if ([item[@"directory"] boolValue]) {
        [self deferExpansion:![item[@"expanded"] boolValue] path:path];
    } else if ([self.delegate openPath:path]) {
        [self.outline.window makeFirstResponder:self.outline];
    }
}
- (void)quickOpen:(id)sender {
    NSWindow *parent = self.view.window ?: NSApp.keyWindow;
    if (parent && !parent.attachedSheet && !parent.sheetParent)
        [[RNQuickOpen new] presentIn:parent delegate:self.delegate];
}
@end
