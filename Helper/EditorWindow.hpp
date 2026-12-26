#pragma once
#include "Processor.hpp"

NSView *parameterEditor(Processor *);

/** The slot owns this window and its processor. Closing ends the presentation even if AppKit retains the window. */
@interface MMREditorWindow : NSWindow <NSWindowDelegate>
- (instancetype)initWithProcessor:(Processor *)processor view:(NSView *)view title:(NSString *)title;
- (void)restoreTopLeft:(NSPoint)point;
@property(nonatomic, readonly) BOOL shown;
- (BOOL)present;
- (void)detach;
@end
