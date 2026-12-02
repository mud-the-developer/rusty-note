#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@protocol RNNavigationDelegate <NSObject>
- (NSDictionary *)request:(NSDictionary *)cmd;
- (BOOL)openPath:(NSString *)path;
- (void)message:(NSString *)text error:(BOOL)error;
- (void)focusDocument;
- (void)chooseWorkspace:(id)sender;
@end

@interface RNNavigation : NSObject
- (instancetype)initWithDelegate:(id<RNNavigationDelegate>)delegate;
@property(nonatomic, readonly) NSView *view;
// The keyboard selection (file or directory), not necessarily the open note.
@property(nonatomic, readonly, nullable) NSString *selectedPath;
- (void)refreshForPath:(nullable NSString *)activePath;
- (void)quickOpen:(id)sender;
@end

NS_ASSUME_NONNULL_END
