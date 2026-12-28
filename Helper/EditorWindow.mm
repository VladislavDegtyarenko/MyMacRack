#include "EditorWindow.hpp"

@implementation MMREditorWindow {
    Processor *_processor;
    NSView *_editor;
    BOOL _sizing;
}

/** Keep the editor inside a stable container so AppKit cannot overwrite plug-in size requests. */
- (instancetype)initWithProcessor:(Processor *)processor view:(NSView *)view title:(NSString *)title {
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable;
    if (!processor || processor->canResize()) {
        style |= NSWindowStyleMaskResizable;
    }

    NSRect rect = NSMakeRect(0, 0, view.frame.size.width, view.frame.size.height);
    self = [super initWithContentRect:rect styleMask:style backing:NSBackingStoreBuffered defer:NO];
    if (self) {
        _processor = processor;
        _editor = view;
        self.title = title;
        self.releasedWhenClosed = NO;
        self.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace | NSWindowCollectionBehaviorFullScreenAuxiliary;
        self.contentMinSize = NSMakeSize(MIN(320, rect.size.width), MIN(160, rect.size.height));
        self.delegate = self;
        view.autoresizingMask = processor ? NSViewNotSizable : NSViewWidthSizable | NSViewHeightSizable;
        view.postsFrameChangedNotifications = YES;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(editorResized:)
                                                 name:NSViewFrameDidChangeNotification object:view];
        [view setFrameOrigin:NSZeroPoint];
        [self.contentView addSubview:view];
        [self center];
        static NSPoint cascade = NSZeroPoint;
        cascade = [self cascadeTopLeftFromPoint:cascade];
    }
    return self;
}

/** Keep the title bar reachable even when the previous display has been disconnected. */
- (void)restoreTopLeft:(NSPoint)point {
    if (!std::isfinite(point.x) || !std::isfinite(point.y)) {
        return;
    }

    NSScreen *target = NSScreen.mainScreen;
    for (NSScreen *screen in NSScreen.screens) {
        if (NSPointInRect(NSMakePoint(point.x, point.y - 1), screen.frame)) {
            target = screen;
            break;
        }
    }

    if (target) {
        NSRect bounds = target.visibleFrame;
        point.x = MAX(NSMinX(bounds), MIN(point.x, NSMaxX(bounds) - NSWidth(self.frame)));
        point.y = MIN(NSMaxY(bounds), MAX(point.y, NSMinY(bounds) + NSHeight(self.frame)));
        [self setFrameTopLeftPoint:point];
    }
}

/** Order the requested editor on this Space before activating its process. */
- (BOOL)present {
    if (!_shown && _processor && !_processor->showEditor()) {
        return NO;
    }

    _shown = YES;
    if (self.visible && !self.onActiveSpace) {
        [self orderOut:nil];
    }

    if (self.miniaturized) {
        [self deminiaturize:nil];
    }

    [self makeKeyAndOrderFront:nil];
    [self editorResized:nil];
    [NSApp activateIgnoringOtherApps:YES];
    return YES;
}

/** Notify embedded editors when the close button hides their window. */
- (void)windowWillClose:(NSNotification *)notification {
    if (_shown) {
        _shown = NO;
        notifyHelper(SERVICE_CHAIN | SETTINGS_CHANGED);
        if (_processor) {
            _processor->hideEditor();
        }
    }
}

/** Anchor the upper left corner when a plug-in changes its own size or selects a preset. */
- (void)editorResized:(NSNotification *)notification {
    NSSize size = _editor.frame.size;
    if (_sizing || !_processor || size.width < 2 || size.height < 2) {
        return;
    }

    _sizing = YES;
    NSScreen *screen = self.screen ?: NSScreen.mainScreen;
    if (screen && _processor->canResize()) {
        NSSize limit = [self contentRectForFrameRect:screen.visibleFrame].size;
        if (size.width > limit.width || size.height > limit.height) {
            NSSize fit = NSMakeSize(MIN(size.width, limit.width), MIN(size.height, limit.height));
            _processor->resizeEditor(_processor->adjustSize(fit));
            size = _editor.frame.size;
        }
    }

    NSRect frame = [self frameRectForContentRect:NSMakeRect(0, 0, size.width, size.height)];
    frame.origin = NSMakePoint(NSMinX(self.frame), NSMaxY(self.frame) - frame.size.height);
    if (screen) {
        NSRect bounds = screen.visibleFrame;
        frame.origin.x = MAX(NSMinX(bounds), MIN(frame.origin.x, NSMaxX(bounds) - frame.size.width));
        frame.origin.y = MIN(NSMaxY(bounds) - frame.size.height, MAX(NSMinY(bounds), frame.origin.y));
    }

    if (!NSEqualRects(frame, self.frame)) {
        [self setFrame:frame display:YES];
    }
    _sizing = NO;
}

/** Let the plug-in apply its minimums and aspect ratio to the proposed content size. */
- (NSSize)windowWillResize:(NSWindow *)sender toSize:(NSSize)proposed {
    if (_sizing || !_processor) {
        return proposed;
    }

    NSRect content = [self contentRectForFrameRect:NSMakeRect(0, 0, proposed.width, proposed.height)];
    content.size = _processor->adjustSize(content.size);
    return [self frameRectForContentRect:content].size;
}

- (void)windowDidMove:(NSNotification *)notification {
    notifyHelper(SETTINGS_CHANGED);
}

/** Feed native window drags back to the plug-in, without recursively resizing the window. */
- (void)windowDidResize:(NSNotification *)notification {
    if (_sizing || !_processor || !_processor->canResize()) {
        return;
    }

    _sizing = YES;
    NSSize size = _processor->adjustSize(self.contentView.bounds.size);
    _processor->resizeEditor(size);
    _sizing = NO;
    [self editorResized:nil];
}

- (void)detach {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (_shown || self.visible) {
        [self close];
    }
    self.delegate = nil;
    _processor = nullptr;
    [_editor removeFromSuperview];
    _editor = nil;
}
@end
