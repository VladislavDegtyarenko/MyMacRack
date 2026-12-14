#pragma once
#include "Processor.hpp"

/** The slot owns this window and its processor. Closing hides the editor without unloading it. */
@interface TBEditorWindow : NSWindow <NSWindowDelegate>
- (instancetype)initWithProcessor:(Processor *)processor view:(NSView *)view title:(NSString *)title;
- (BOOL)present;
- (void)detach;
@end
