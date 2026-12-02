#import <AppKit/AppKit.h>

@protocol RNTextActions <NSObject>
- (BOOL)editBlockAtCharacter:(NSUInteger)position;
- (void)finish:(id)sender;
- (void)inputChanged;
@end

@interface RNText : NSTextView
@property(weak) id<RNTextActions> actions;
@property(readonly) NSUInteger paints;
@property(readonly) BOOL composing, styledInput;
@property(readonly) NSRange inputRange;
- (void)beginInput:(NSDictionary *)input
         replacing:(NSRange)range
        attributes:(NSDictionary *)base
             caret:(NSUInteger)caret;
- (void)endInput;
- (NSDictionary *)updateCommand;
- (void)toggleEmphasis:(BOOL)italic;
@end
