#pragma once
#include "Processor.hpp"

NSView *parameterEditor(Processor *);

/** The slot owns this window and its processor. Closing hides the editor without unloading it. */
@interface MMREditorWindow : NSWindow <NSWindowDelegate>
- (instancetype)initWithProcessor:(Processor *)processor view:(NSView *)view title:(NSString *)title;
- (void)restoreTopLeft:(NSPoint)point;
- (BOOL)present;
- (void)detach;
@end
