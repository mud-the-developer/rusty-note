#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const RNBlockIndexAttribute;

/// Render trusted document blocks as native attributed text. Images are resolved
/// only to bounded raster files beside the note; external links remain inert URLs.
FOUNDATION_EXPORT NSAttributedString *RNPreview(NSArray<NSDictionary *> *blocks, NSURL *noteURL,
                                                NSDictionary<NSString *, NSColor *> *palette, CGFloat scale);

NS_ASSUME_NONNULL_END
