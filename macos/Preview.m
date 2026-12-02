#import "Preview.h"

#import <ImageIO/ImageIO.h>
#import <math.h>

NSString *const RNBlockIndexAttribute = @"RNBlockIndexAttribute";

static const NSUInteger RNMaximumImageBytes = 8 * 1024 * 1024;
static const NSUInteger RNMaximumImagePixels = 4000000;
static const NSUInteger RNMaximumImages = 8;

static NSColor *RNColor(NSDictionary<NSString *, NSColor *> *palette, NSString *key, NSColor *fallback) {
    return palette[key] ?: fallback;
}

static NSFont *RNFont(CGFloat size, BOOL bold, BOOL italic, BOOL mono) {
    NSFont *font =
        mono ? [NSFont monospacedSystemFontOfSize:size weight:bold ? NSFontWeightBold : NSFontWeightRegular]
             : [NSFont systemFontOfSize:size weight:bold ? NSFontWeightSemibold : NSFontWeightRegular];
    if (italic) {
        NSFont *italicFont = [[NSFontManager sharedFontManager] convertFont:font
                                                                toHaveTrait:NSItalicFontMask];
        if (italicFont) font = italicFont;
    }
    return font;
}

static NSURL *RNExternalLink(id value) {
    if (![value isKindOfClass:NSString.class]) return nil;
    NSURLComponents *components = [NSURLComponents componentsWithString:value];
    NSString *scheme = components.scheme.lowercaseString;
    if (!([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"] ||
          [scheme isEqualToString:@"mailto"]))
        return nil;
    return components.URL;
}

static NSImage *RNImage(NSString *destination, NSURL *noteURL, NSUInteger *imageCount) {
    if (!destination.length || *imageCount >= RNMaximumImages) return nil;
    NSString *name = destination.stringByRemovingPercentEncoding;
    if (!name.length || name.isAbsolutePath || [name containsString:@":"] || [name containsString:@"\\\\"])
        return nil;
    NSURL *base = noteURL.URLByDeletingLastPathComponent.URLByResolvingSymlinksInPath;
    NSURL *candidate =
        [base URLByAppendingPathComponent:name].URLByResolvingSymlinksInPath.URLByStandardizingPath;
    NSURLRelationship relationship;
    if (![NSFileManager.defaultManager getRelationship:&relationship
                                      ofDirectoryAtURL:base
                                           toItemAtURL:candidate
                                                 error:NULL] ||
        relationship != NSURLRelationshipContains)
        return nil;
    NSString *extension = candidate.pathExtension.lowercaseString;
    if (![@[ @"png", @"jpg", @"jpeg", @"gif", @"tif", @"tiff", @"bmp", @"webp" ] containsObject:extension])
        return nil;
    NSNumber *regular = nil, *size = nil;
    if (![candidate getResourceValue:&regular forKey:NSURLIsRegularFileKey error:NULL] ||
        !regular.boolValue || ![candidate getResourceValue:&size forKey:NSURLFileSizeKey error:NULL] ||
        size.unsignedLongLongValue > RNMaximumImageBytes)
        return nil;
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)candidate, NULL);
    if (!source) return nil;
    NSString *type = (__bridge NSString *)CGImageSourceGetType(source);
    if (![@[
            @"public.png", @"public.jpeg", @"com.compuserve.gif", @"public.tiff", @"com.microsoft.bmp",
            @"org.webmproject.webp"
        ] containsObject:type ?: @""]) {
        CFRelease(source);
        return nil;
    }
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    NSUInteger width = [properties[(NSString *)kCGImagePropertyPixelWidth] unsignedIntegerValue];
    NSUInteger height = [properties[(NSString *)kCGImagePropertyPixelHeight] unsignedIntegerValue];
    NSImage *image = nil;
    if (width && height && width <= RNMaximumImagePixels / height) {
        CGImageRef cgImage = CGImageSourceCreateImageAtIndex(source, 0, NULL);
        if (cgImage) {
            image = [[NSImage alloc] initWithCGImage:cgImage size:NSMakeSize(width, height)];
            CGImageRelease(cgImage);
            (*imageCount)++;
        }
    }
    CFRelease(source);
    return image;
}

// The sidebar can change the text column width without changing the note.
// Let TextKit resize an already decoded attachment when it lays out the line.
@interface RNImageAttachment : NSTextAttachment
@end
@implementation RNImageAttachment
- (CGRect)boundsIn:(NSTextContainer *)container line:(CGRect)line {
    NSSize image = self.image.size;
    CGFloat width = MIN(240, MAX(1, line.size.width - 2 * container.lineFragmentPadding));
    CGFloat scale = MIN(1, MIN(width / image.width, 180 / image.height));
    return CGRectMake(0, 0, image.width * scale, image.height * scale);
}
- (CGRect)attachmentBoundsForTextContainer:(NSTextContainer *)container proposedLineFragment:(CGRect)line
                             glyphPosition:(CGPoint)position characterIndex:(NSUInteger)index {
    return [self boundsIn:container line:line];
}
- (CGRect)attachmentBoundsForAttributes:(NSDictionary *)attrs location:(id<NSTextLocation>)location
                          textContainer:(NSTextContainer *)container proposedLineFragment:(CGRect)line
                               position:(CGPoint)position {
    return [self boundsIn:container line:line];
}
@end

static void RNAppend(NSMutableAttributedString *output, NSString *text, NSDictionary *attributes) {
    if (text.length)
        [output appendAttributedString:[[NSAttributedString alloc] initWithString:text
                                                                       attributes:attributes]];
}

NSAttributedString *RNPreview(NSArray<NSDictionary *> *blocks, NSURL *noteURL,
                              NSDictionary<NSString *, NSColor *> *palette, CGFloat scale) {
    NSColor *ink = RNColor(palette, @"ink", NSColor.labelColor);
    NSColor *muted = RNColor(palette, @"muted", NSColor.secondaryLabelColor);
    NSColor *accent = RNColor(palette, @"accent", NSColor.controlAccentColor);
    NSColor *panel = RNColor(palette, @"panel", NSColor.textBackgroundColor);
    NSColor *line = RNColor(palette, @"line", NSColor.separatorColor);
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] init];
    NSUInteger imageCount = 0;
    CGFloat factor = isfinite(scale) && scale > 0 ? MIN(scale, 3.0) : 1.0;
    for (NSUInteger index = 0; index < blocks.count; index++) {
        NSDictionary *block = blocks[index];
        NSString *kind = [block[@"kind"] isKindOfClass:NSString.class] ? block[@"kind"] : @"paragraph";
        NSString *text = [block[@"text"] isKindOfClass:NSString.class] ? block[@"text"] : @"";
        CGFloat size = 14 * factor;
        NSColor *color = ink;
        BOOL bold = NO, mono = NO;
        CGFloat before = 3 * factor, after = 7 * factor, indent = 0;
        if ([kind isEqualToString:@"heading"]) {
            NSInteger level = [block[@"level"] respondsToSelector:@selector(integerValue)]
                                  ? [block[@"level"] integerValue]
                                  : 2;
            size = (level <= 1 ? 25 : level == 2 ? 21 : level == 3 ? 18 : 16) * factor;
            bold = YES;
            before = 12 * factor;
            after = 6 * factor;
        } else if ([kind isEqualToString:@"code"]) {
            mono = YES;
            size = 13 * factor;
            color = ink;
            before = 7 * factor;
            after = 9 * factor;
        } else if ([kind isEqualToString:@"quote"]) {
            color = muted;
            indent = 12 * factor;
            before = 5 * factor;
        } else if ([kind isEqualToString:@"list"]) {
            indent = MAX(0, [block[@"indent"] respondsToSelector:@selector(integerValue)]
                                ? [block[@"indent"] integerValue]
                                : 0) *
                     16 * factor;
        } else if ([kind isEqualToString:@"table"]) {
            before = 6 * factor;
            after = 9 * factor;
        } else if ([kind isEqualToString:@"rule"]) {
            text = @"────────";
            color = line;
        }
        NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
        paragraph.lineBreakMode = NSLineBreakByWordWrapping;
        paragraph.paragraphSpacingBefore = before;
        paragraph.paragraphSpacing = after;
        paragraph.headIndent = indent;
        paragraph.firstLineHeadIndent = indent;
        NSMutableDictionary *base = [@{
            NSFontAttributeName : RNFont(size, bold, NO, mono),
            NSForegroundColorAttributeName : color,
            NSParagraphStyleAttributeName : paragraph,
            RNBlockIndexAttribute : @(index)
        } mutableCopy];
        NSUInteger start = result.length;
        if ([kind isEqualToString:@"table"] && [block[@"rows"] isKindOfClass:NSArray.class]) {
            for (NSArray *row in block[@"rows"]) {
                if (![row isKindOfClass:NSArray.class]) continue;
                NSString *rowText = [row componentsJoinedByString:@"   │   "];
                RNAppend(result, rowText, base);
                RNAppend(result, @"\n", base);
            }
        } else if ([kind isEqualToString:@"image"]) {
            NSImage *image = RNImage([block[@"image"] isKindOfClass:NSString.class] ? block[@"image"] : @"",
                                     noteURL, &imageCount);
            if (image) {
                NSTextAttachment *attachment = [RNImageAttachment new];
                attachment.image = image;
                [result
                    appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
            } else
                RNAppend(result, text.length ? text : @"[Image unavailable]", base);
        } else {
            NSArray *runs = [block[@"runs"] isKindOfClass:NSArray.class] ? block[@"runs"] : @[];
            NSUInteger cursor = 0;
            for (NSDictionary *run in runs) {
                if (![run isKindOfClass:NSDictionary.class]) continue;
                NSUInteger offset = MIN(text.length, [run[@"start"] unsignedIntegerValue]);
                NSUInteger length = MIN(text.length - offset, [run[@"len"] unsignedIntegerValue]);
                if (offset > cursor)
                    RNAppend(result, [text substringWithRange:NSMakeRange(cursor, offset - cursor)], base);
                if (!length) {
                    cursor = MAX(cursor, offset);
                    continue;
                }
                NSMutableDictionary *attrs = [base mutableCopy];
                attrs[NSFontAttributeName] =
                    RNFont(size, bold || [run[@"bold"] boolValue], [run[@"italic"] boolValue],
                           mono || [run[@"code"] boolValue]);
                if ([run[@"strike"] boolValue])
                    attrs[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
                NSURL *link = RNExternalLink(run[@"link"]);
                if (link) {
                    attrs[NSLinkAttributeName] = link;
                    attrs[NSForegroundColorAttributeName] = accent;
                }
                RNAppend(result, [text substringWithRange:NSMakeRange(offset, length)], attrs);
                cursor = offset + length;
            }
            if (cursor < text.length) RNAppend(result, [text substringFromIndex:cursor], base);
        }
        if (result.length == start || [result.string characterAtIndex:result.length - 1] != '\n')
            RNAppend(result, @"\n", base);
        if (result.length > start) {
            [result addAttribute:NSParagraphStyleAttributeName
                           value:paragraph
                           range:NSMakeRange(start, result.length - start)];
            [result addAttribute:RNBlockIndexAttribute
                           value:@(index)
                           range:NSMakeRange(start, result.length - start)];
            if ([kind isEqualToString:@"code"]) {
                [result addAttribute:NSBackgroundColorAttributeName
                               value:panel
                               range:NSMakeRange(start, result.length - start)];
            }
            if ([kind isEqualToString:@"list"] && [block[@"task"] isKindOfClass:NSNumber.class] &&
                text.length) {
                NSString *taskURL = [NSString stringWithFormat:@"rustynote-task:%lu", (unsigned long)index];
                [result addAttribute:NSLinkAttributeName
                               value:[NSURL URLWithString:taskURL]
                               range:NSMakeRange(start, 1)];
            }
        }
    }
    return result;
}
