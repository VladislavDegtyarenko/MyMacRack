#include "EditorWindow.hpp"

@interface MMRParameterEditor : NSView <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate>
- (instancetype)initWithProcessor:(Processor *)processor;
@end

@implementation MMRParameterEditor {
    Processor *_processor;
    std::vector<Control> _controls;
    std::vector<size_t> _rows;
    NSTableView *_table;
    NSTextField *_empty;
}

- (instancetype)initWithProcessor:(Processor *)processor {
    self = [super initWithFrame:NSMakeRect(0, 0, 560, 420)];
    if (!self) {
        return nil;
    }

    _processor = processor;
    _controls = processor->controls();
    NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSMakeRect(16, 376, 528, 28)];
    search.placeholderString = @"Search parameters";
    search.delegate = self;
    search.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [self addSubview:search];

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 560, 362)];
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.hasVerticalScroller = YES;
    _table = [[NSTableView alloc] initWithFrame:scroll.contentView.bounds];
    _table.headerView = nil;
    _table.style = NSTableViewStylePlain;
    _table.rowHeight = 56;
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    _table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"Parameter"];
    column.width = scroll.contentSize.width;
    [_table addTableColumn:column];
    _table.dataSource = self;
    _table.delegate = self;
    scroll.documentView = _table;
    [self addSubview:scroll];

    _empty = [NSTextField labelWithString:@""];
    _empty.alignment = NSTextAlignmentCenter;
    _empty.textColor = NSColor.secondaryLabelColor;
    _empty.frame = NSMakeRect(0, 170, 560, 22);
    _empty.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin;
    [self addSubview:_empty];
    [self filter:@""];
    search.enabled = !_rows.empty();
    CGFloat height = 72 + 58 * std::clamp<size_t>(_rows.size(), 2, 6);
    [self setFrameSize:NSMakeSize(560, height)];
    return self;
}

- (void)controlTextDidChange:(NSNotification *)notification {
    [self filter:[notification.object stringValue]];
}

- (void)filter:(NSString *)query {
    _rows.clear();
    for (size_t i = 0; i < _controls.size(); ++i) {
        auto &c = _controls[i];
        if (!c.name.length) {
            c.name = [NSString stringWithFormat:@"Parameter %u", c.id];
        }

        if (std::isfinite(c.minimum) && std::isfinite(c.maximum) && c.maximum > c.minimum &&
            (!query.length || [c.name localizedCaseInsensitiveContainsString:query])) {
            _rows.push_back(i);
        }
    }

    _empty.hidden = !_rows.empty();
    _empty.stringValue = query.length ? @"No matching parameters" : @"This effect has no editable parameters.";
    [_table reloadData];
    if (!_rows.empty()) {
        [_table scrollRowToVisible:0];
    }
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return _rows.size();
}

- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    auto index = _rows[row];
    auto &c = _controls[index];
    CGFloat width = column.width;
    NSView *cell = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, table.rowHeight)];
    NSTextField *name = [NSTextField labelWithString:c.name];
    name.frame = NSMakeRect(12, 30, width - 190, 18);
    name.autoresizingMask = NSViewWidthSizable;
    name.lineBreakMode = NSLineBreakByTruncatingMiddle;
    name.toolTip = c.name;
    [cell addSubview:name];

    NSTextField *value = [NSTextField labelWithString:@""];
    value.tag = 1;
    value.frame = NSMakeRect(width - 174, 30, 152, 18);
    value.autoresizingMask = NSViewMinXMargin;
    value.alignment = NSTextAlignmentRight;
    value.textColor = NSColor.secondaryLabelColor;
    value.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    [cell addSubview:value];

    NSSlider *slider = [NSSlider sliderWithValue:c.minimum minValue:c.minimum maxValue:c.maximum
                                         target:self action:@selector(change:)];
    slider.frame = NSMakeRect(12, 6, width - 60, 22);
    slider.autoresizingMask = NSViewWidthSizable;
    slider.tag = 2;
    slider.identifier = @(index).stringValue;
    slider.continuous = YES;
    slider.accessibilityLabel = c.name;
    [cell addSubview:slider];

    NSImage *icon = [NSImage imageWithSystemSymbolName:@"arrow.counterclockwise" accessibilityDescription:@"Reset"];
    NSButton *reset = [NSButton buttonWithImage:icon target:self action:@selector(reset:)];
    reset.frame = NSMakeRect(width - 42, 6, 22, 22);
    reset.bordered = NO;
    reset.autoresizingMask = NSViewMinXMargin;
    reset.toolTip = [@"Reset " stringByAppendingString:c.name];
    reset.accessibilityLabel = reset.toolTip;
    double current = _processor->readValue(c.id);
    slider.enabled = std::isfinite(current);
    reset.enabled = slider.enabled && std::isfinite(c.initial);
    [cell addSubview:reset];
    [self show:current slider:slider];
    return cell;
}

- (void)show:(double)number slider:(NSSlider *)slider {
    auto &c = _controls[slider.identifier.integerValue];
    NSTextField *value = (NSTextField *)[slider.superview viewWithTag:1];
    if (!std::isfinite(number)) {
        value.stringValue = @"Unavailable";
        return;
    }

    slider.doubleValue = number;
    NSString *text = _processor->displayValue(c.id, number);
    if (!text.length) {
        text = [NSString stringWithFormat:@"%.5g", number];
    }

    if (c.unit.length && ![text localizedCaseInsensitiveContainsString:c.unit]) {
        text = [NSString stringWithFormat:@"%@ %@", text, c.unit];
    }

    value.stringValue = text;
    value.toolTip = text;
    slider.accessibilityValueDescription = text;
}

- (void)change:(NSSlider *)slider {
    auto &c = _controls[slider.identifier.integerValue];
    double value = slider.doubleValue;
    if (c.step > 0) {
        value = c.minimum + round((value - c.minimum) / c.step) * c.step;
    }

    value = std::clamp(value, c.minimum, c.maximum);
    if (!_processor->writeValue(c.id, value)) {
        value = _processor->readValue(c.id);
        NSBeep();
    }

    [self show:value slider:slider];
}

- (void)reset:(NSButton *)button {
    NSSlider *slider = (NSSlider *)[button.superview viewWithTag:2];
    slider.doubleValue = _controls[slider.identifier.integerValue].initial;
    [self change:slider];
}
@end

/** Use only the parameters exposed by this running instance. */
NSView *parameterEditor(Processor *processor) {
    return [[MMRParameterEditor alloc] initWithProcessor:processor];
}
