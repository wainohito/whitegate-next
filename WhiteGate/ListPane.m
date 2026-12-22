#import "ListPane.h"

@interface ListPane ()
- (NSNumber *)indexIn:(NSTableColumn *)col row:(NSInteger)r;
@end

/* A pop-up column: the pop-up in the rows that have a choice, text in the
 * others. Through dataCellForRow:, which the theme (Eau) draws with; it
 * does not ask the delegate's tableView:dataCellForTableColumn:row:. */
@interface PopUpColumn : NSTableColumn
@property (weak) ListPane *pane;
@property (strong) NSCell *popUp;
@end

@implementation PopUpColumn
- (NSCell *)dataCellForRow:(NSInteger)row
{
  ListPane *p = _pane;
  return p && [p indexIn:self row:row] ? _popUp : [self dataCell];
}
@end

/* A table whose menu (the right button) is for the row under the
 * pointer: that row is chosen first, as on macOS. */
@interface RowTable : NSTableView
@end

@implementation RowTable
- (NSMenu *)menuForEvent:(NSEvent *)e
{
  NSInteger r = [self rowAtPoint:[self convertPoint:[e locationInWindow] fromView:nil]];
  if (r < 0)
    return nil;
  if (![self isRowSelected:r])
    [self selectRowIndexes:[NSIndexSet indexSetWithIndex:r] byExtendingSelection:NO];
  return [self menu];
}
@end

@implementation ListPane {
  NSArray *columns;
  BOOL filling;
  NSMutableDictionary *popups, *texts; /* column identifier -> its two cells */
}

- (instancetype)initWithFrame:(NSRect)frame columns:(NSArray *)cols autosave:(NSString *)name
{
  if (!(self = [super init]))
    return nil;
  columns = cols;
  _rows = @[];
  _view = [[NSScrollView alloc] initWithFrame:frame];
  [_view setHasVerticalScroller:YES];
  [_view setHasHorizontalScroller:NO];
  [_view setBorderType:NSBezelBorder];
  [_view setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  _table = [[RowTable alloc] initWithFrame:[[_view contentView] bounds]];
  popups = [NSMutableDictionary dictionary];
  texts = [NSMutableDictionary dictionary];
  for (NSArray *c in cols) {
    NSTableColumn *col = [c count] > 3 ? [[PopUpColumn alloc] initWithIdentifier:c[0]]
                                       : [[NSTableColumn alloc] initWithIdentifier:c[0]];
    [[col headerCell] setStringValue:c[1]];
    [col setWidth:[c[2] floatValue]];
    [col setEditable:NO];
    if ([c[0] isEqual:@"icon"]) {
      [col setDataCell:[NSImageCell new]];
      [col setMinWidth:[c[2] floatValue]];
      [col setMaxWidth:[c[2] floatValue]];
      [col setResizingMask:NSTableColumnNoResizing];
    } else {
      [col setMinWidth:40];
      [[col dataCell] setLineBreakMode:NSLineBreakByTruncatingTail];
    }
    if ([c count] > 3) {
      NSPopUpButtonCell *pop = [[NSPopUpButtonCell alloc] initTextCell:@"" pullsDown:NO];
      [pop addItemsWithTitles:c[3]];
      [pop setBordered:NO];
      [pop setControlSize:NSSmallControlSize];
      [pop setFont:[[col dataCell] font]];
      popups[c[0]] = pop;
      texts[c[0]] = [col dataCell];
      [(PopUpColumn *)col setPane:self];
      [(PopUpColumn *)col setPopUp:pop];
      [col setEditable:YES];
    }
    [_table addTableColumn:col];
  }
  [_table setRowHeight:20];
  [_table setColumnAutoresizingStyle:NSTableViewLastColumnOnlyAutoresizingStyle];
  [_table setAllowsMultipleSelection:NO];
  [_table setAllowsEmptySelection:YES];
  [_table setDataSource:self];
  [_table setDelegate:self];
  [_table setTarget:self];
  [_table setDoubleAction:@selector(doubleClicked:)];
  if (name) {
    [_table setAutosaveName:name];
    [_table setAutosaveTableColumns:YES];
  }
  [_view setDocumentView:_table];
  return self;
}

- (void)setRows:(NSArray *)rows
{
  id key = [self chosen][@"key"];
  _rows = [rows copy];
  filling = YES;
  [_table reloadData];
  NSUInteger at = NSNotFound;
  if (key)
    for (NSUInteger i = 0; i < [_rows count] && at == NSNotFound; i++)
      if ([_rows[i][@"key"] isEqual:key])
        at = i;
  if (at != NSNotFound)
    [_table selectRow:at byExtendingSelection:NO];
  else
    [_table deselectAll:nil];
  filling = NO;
  if (key && at == NSNotFound)
    [self tell];
}

- (NSDictionary *)chosen
{
  NSInteger r = [_table selectedRow];
  return r >= 0 && r < (NSInteger)[_rows count] ? _rows[r] : nil;
}

- (void)setMenu:(NSMenu *)menu
{
  [_table setMenu:menu];
}

- (void)doubleClicked:(id)sender
{
  id t = _target;
  if (t && _doubleAction && [_table clickedRow] >= 0)
    [NSApp sendAction:_doubleAction to:t from:self];
}

- (NSString *)chosenText
{
  NSDictionary *row = [self chosen];
  if (!row)
    return nil;
  NSMutableArray *parts = [NSMutableArray array];
  for (NSArray *c in columns) {
    id v = row[c[0]];
    if ([v isKindOfClass:[NSString class]] && [v length])
      [parts addObject:v];
  }
  return [parts componentsJoinedByString:@"\t"];
}

- (void)tell
{
  id t = _target;
  if (t && _action)
    [NSApp sendAction:_action to:t from:self];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)v
{
  return [_rows count];
}

/* The row's choice in a pop-up column, or nil where it shows text. */
- (NSNumber *)indexIn:(NSTableColumn *)col row:(NSInteger)r
{
  if (!popups[[col identifier]] || r < 0 || r >= (NSInteger)[_rows count])
    return nil;
  id i = _rows[r][[[col identifier] stringByAppendingString:@"Index"]];
  return [i isKindOfClass:[NSNumber class]] ? i : nil;
}

- (id)tableView:(NSTableView *)v objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)r
{
  if (r < 0 || r >= (NSInteger)[_rows count])
    return nil;
  NSNumber *i = [self indexIn:col row:r];
  if (i)
    return i;
  id o = _rows[r][[col identifier]];
  return o == [NSNull null] ? nil : o;
}

- (NSCell *)tableView:(NSTableView *)v dataCellForTableColumn:(NSTableColumn *)col row:(NSInteger)r
{
  if (!col)
    return nil;
  NSString *ident = [col identifier];
  if (!popups[ident])
    return [col dataCell];
  return [self indexIn:col row:r] ? popups[ident] : texts[ident];
}

- (BOOL)tableView:(NSTableView *)v shouldEditTableColumn:(NSTableColumn *)col row:(NSInteger)r
{
  return [self indexIn:col row:r] != nil;
}

- (void)tableView:(NSTableView *)v setObjectValue:(id)value forTableColumn:(NSTableColumn *)col row:(NSInteger)r
{
  if (![self indexIn:col row:r])
    return;
  _choiceColumn = [col identifier];
  _choice = [value integerValue];
  _choiceRow = _rows[r];
  id t = _target;
  if (t && _choiceAction)
    [NSApp sendAction:_choiceAction to:t from:self];
}

- (void)tableViewSelectionDidChange:(NSNotification *)n
{
  if (!filling)
    [self tell];
}

@end
