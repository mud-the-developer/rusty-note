#import "NoteText.h"

// Font fallback for Hangul can change the displayed font. Do not infer Markdown
// emphasis from a fallback font or from temporary input-method attributes.
static NSString *const RNEmphasis = @"RNMarkdownEmphasis";
enum { RNBold = 1, RNItalic = 2 };

static BOOL containsRange(NSRange outer, NSRange inner) {
    return outer.location != NSNotFound && inner.location >= outer.location &&
           inner.location <= NSMaxRange(outer) && inner.length <= NSMaxRange(outer) - inner.location;
}

static BOOL validUTF16(NSString *s, NSRange range) {
    CFStringInlineBuffer buf;
    CFStringInitInlineBuffer((__bridge CFStringRef)s, &buf, CFRangeMake(range.location, range.length));
    for (NSUInteger i = 0; i < range.length; ++i) {
        UniChar c = CFStringGetCharacterFromInlineBuffer(&buf, i);
        if (!c || CFStringIsSurrogateLowCharacter(c))
            return NO;
        if (CFStringIsSurrogateHighCharacter(c) &&
            (++i == range.length ||
             !CFStringIsSurrogateLowCharacter(CFStringGetCharacterFromInlineBuffer(&buf, i))))
            return NO;
    }
    return YES;
}

@implementation RNText {
    NSUInteger _start, _tail, _markStart, _markTail, _markStyle, _markDepth;
    BOOL _trackingMark;
    NSAttributedString *_beforeMark;
    NSArray<NSDictionary *> *_styles;
    NSString *_newline;
}
- (void)drawRect:(NSRect)rect {
    _paints++;
    [super drawRect:rect];
}
- (void)mouseDown:(NSEvent *)event {
    if (!self.editable && event.clickCount == 2) {
        NSUInteger i = [self characterIndexForInsertionAtPoint:[self convertPoint:event.locationInWindow
                                                                         fromView:nil]];
        if ([self.actions editBlockAtCharacter:i])
            return;
    }
    [super mouseDown:event];
}
- (void)paste:(id)sender {
    [self pasteAsPlainText:sender];
}
- (void)cancelOperation:(id)sender {
    if (self.editable && !self.composing)
        [self.actions finish:sender];
    else
        [super cancelOperation:sender];
}
- (BOOL)styledInput {
    return _styles != nil;
}
- (BOOL)composing {
    return _trackingMark || _markDepth || self.hasMarkedText;
}
- (NSRange)inputRange {
    NSUInteger n = self.string.length;
    if (!self.editable || _start > n || _tail > n - _start)
        return NSMakeRange(NSNotFound, 0);
    return NSMakeRange(_start, n - _start - _tail);
}
- (void)endInput {
    self.editable = NO;
    self.allowsUndo = NO;
    [self.undoManager removeAllActions];
    _styles = nil;
    _beforeMark = nil;
    _trackingMark = NO;
}
- (void)beginInput:(NSDictionary *)input
         replacing:(NSRange)range
        attributes:(NSDictionary *)base
             caret:(NSUInteger)caret {
    NSString *text = input[@"text"];
    _start = range.location;
    _tail = self.string.length - NSMaxRange(range);
    _newline = input[@"newline"];
    NSMutableAttributedString *replacement = [[NSMutableAttributedString alloc] initWithString:text
                                                                                    attributes:base];
    NSArray *runs = input[@"styles"];
    if (runs) {
        NSMutableArray *variants = [NSMutableArray arrayWithCapacity:4];
        for (NSUInteger style = 0; style < 4; style++) {
            NSMutableDictionary *attrs = [base mutableCopy];
            NSFontTraitMask traits =
                (style & RNBold ? NSBoldFontMask : 0) | (style & RNItalic ? NSItalicFontMask : 0);
            if (traits)
                attrs[NSFontAttributeName] =
                    [NSFontManager.sharedFontManager convertFont:base[NSFontAttributeName]
                                                     toHaveTrait:traits];
            attrs[RNEmphasis] = @(style);
            [variants addObject:attrs];
        }
        _styles = variants;
        for (NSDictionary *span in runs) {
            NSUInteger style =
                ([span[@"bold"] boolValue] ? RNBold : 0) | ([span[@"italic"] boolValue] ? RNItalic : 0);
            [replacement addAttributes:_styles[style]
                                 range:NSMakeRange([span[@"start"] unsignedIntegerValue],
                                                   [span[@"len"] unsignedIntegerValue])];
        }
    } else
        _styles = nil;
    [self.textStorage replaceCharactersInRange:range withAttributedString:replacement];
    self.editable = YES;
    self.allowsUndo = YES;
    [self.undoManager removeAllActions];
    caret = MIN(caret, text.length);
    self.selectedRange = NSMakeRange(_start + caret, 0);
    self.typingAttributes = text.length
                                ? [replacement attributesAtIndex:caret ? caret - 1 : 0 effectiveRange:NULL]
                                : (_styles.firstObject ?: base);
    [self scrollRangeToVisible:self.selectedRange];
}
- (BOOL)shouldChangeTextInRanges:(NSArray<NSValue *> *)ranges
              replacementStrings:(NSArray<NSString *> *)strings {
    for (NSValue *value in ranges)
        if (!containsRange(self.inputRange, value.rangeValue))
            return NO;
    return [super shouldChangeTextInRanges:ranges replacementStrings:strings];
}
- (BOOL)shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)string {
    if (!containsRange(self.inputRange, range))
        return NO;
    if (!self.composing && [string containsString:@"\n"] && (_styles || [_newline isEqual:@"\r\n"])) {
        NSString *normal = [string stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
        if (!_styles)
            normal = [normal stringByReplacingOccurrencesOfString:@"\n" withString:_newline];
        if (![string isEqual:normal]) {
            [self insertText:normal replacementRange:range];
            return NO;
        }
    }
    return [super shouldChangeTextInRange:range replacementString:string];
}
- (NSUInteger)styleForInsertion:(NSRange)r {
    NSNumber *typing = self.typingAttributes[RNEmphasis];
    if (r.length) {
        NSRange uniform;
        NSNumber *style = [self.textStorage attribute:RNEmphasis
                                              atIndex:r.location
                                longestEffectiveRange:&uniform
                                              inRange:r];
        if (NSEqualRanges(uniform, r))
            return style.unsignedIntegerValue;
    }
    if (typing || !self.inputRange.length)
        return typing.unsignedIntegerValue;
    NSUInteger index = r.location > _start ? r.location - 1 : _start;
    return [[self.textStorage attribute:RNEmphasis atIndex:index effectiveRange:NULL] unsignedIntegerValue];
}
- (void)setMarkedText:(id)string selectedRange:(NSRange)selection replacementRange:(NSRange)replacement {
    NSRange target = replacement.location != NSNotFound
                         ? replacement
                         : (self.hasMarkedText ? self.markedRange : self.selectedRange);
    if (!containsRange(self.inputRange, target))
        return;
    if (!_trackingMark) {
        _trackingMark = YES;
        _markStart = target.location;
        _markTail = self.string.length - NSMaxRange(target);
        if (_styles) {
            _beforeMark = [self.textStorage attributedSubstringFromRange:target];
            _markStyle = [self styleForInsertion:target];
        }
    }
    _markDepth++;
    [super setMarkedText:string selectedRange:selection replacementRange:replacement];
    _markDepth--;
    [self finishMarkIfSettled];
}
- (void)insertText:(id)string replacementRange:(NSRange)replacement {
    _markDepth += _trackingMark;
    BOOL tracking = _trackingMark;
    [super insertText:string replacementRange:replacement];
    if (tracking)
        _markDepth--;
    [self finishMarkIfSettled];
}
- (void)unmarkText {
    [super unmarkText];
    [self finishMarkIfSettled];
}
- (void)finishMarkIfSettled {
    if (!_trackingMark || _markDepth || self.hasMarkedText)
        return;
    NSUInteger n = self.string.length;
    if (_beforeMark && _markStart <= n && _markTail <= n - _markStart) {
        NSRange committed = NSMakeRange(_markStart, n - _markStart - _markTail);
        if (containsRange(self.inputRange, committed)) {
            if ([_beforeMark.string isEqual:[self.string substringWithRange:committed]]) {
                // A canceled/reverted composition must not normalize the original Markdown spelling.
                [_beforeMark
                    enumerateAttributesInRange:NSMakeRange(0, _beforeMark.length)
                                       options:0
                                    usingBlock:^(NSDictionary *attrs, NSRange r, BOOL *stop) {
                                        [self.textStorage
                                            setAttributes:attrs
                                                    range:NSMakeRange(committed.location + r.location,
                                                                      r.length)];
                                    }];
            } else if (committed.length) {
                [self.textStorage addAttributes:_styles[_markStyle] range:committed];
            }
            self.typingAttributes = _styles[_markStyle];
        }
    }
    _beforeMark = nil;
    _trackingMark = NO;
    [self.actions inputChanged];
}
- (NSDictionary *)updateCommand {
    NSRange r = self.inputRange;
    if (self.composing || r.location == NSNotFound || !validUTF16(self.string, r))
        return nil;
    NSString *text = [self.string substringWithRange:r];
    if (!_styles)
        return @{@"cmd" : @"update", @"text" : text};
    NSMutableArray *runs = [NSMutableArray new];
    [self.textStorage enumerateAttribute:RNEmphasis
                                 inRange:r
                                 options:0
                              usingBlock:^(NSNumber *style, NSRange run, BOOL *stop) {
                                  [runs addObject:@{
                                      @"start" : @(run.location - r.location),
                                      @"len" : @(run.length),
                                      @"bold" : (style.unsignedIntegerValue & RNBold) ? @YES : @NO,
                                      @"italic" : (style.unsignedIntegerValue & RNItalic) ? @YES : @NO
                                  }];
                              }];
    return @{@"cmd" : @"update", @"text" : text, @"styles" : runs};
}
- (void)toggleEmphasis:(BOOL)italic {
    NSRange r = self.selectedRange;
    if (self.composing || !containsRange(self.inputRange, r))
        return;
    if (!_styles) {
        if (!r.length)
            return;
        NSString *mark = italic ? @"*" : @"**";
        [self insertText:[NSString stringWithFormat:@"%@%@%@", mark, [self.string substringWithRange:r], mark]
            replacementRange:r];
        return;
    }
    NSUInteger mask = italic ? RNItalic : RNBold;
    if (!r.length) {
        self.typingAttributes = _styles[[self styleForInsertion:r] ^ mask];
        return;
    }
    NSAttributedString *before = [self.textStorage attributedSubstringFromRange:r];
    NSRange all = NSMakeRange(0, r.length);
    __block BOOL enable = NO;
    [before enumerateAttribute:RNEmphasis
                       inRange:all
                       options:0
                    usingBlock:^(NSNumber *v, NSRange span, BOOL *stop) {
                        if (!(v.unsignedIntegerValue & mask))
                            *stop = enable = YES;
                    }];
    NSMutableAttributedString *after = [before mutableCopy];
    [before enumerateAttribute:RNEmphasis
                       inRange:all
                       options:0
                    usingBlock:^(NSNumber *v, NSRange span, BOOL *stop) {
                        NSUInteger style =
                            enable ? v.unsignedIntegerValue | mask : v.unsignedIntegerValue & ~mask;
                        [after addAttributes:self->_styles[style] range:span];
                    }];
    [self insertText:after replacementRange:r];
    self.selectedRange = r;
}
@end
