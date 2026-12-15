/* A table of rows ready to be shown: each row a dictionary from column
 * identifier to its text (or, for the "icon" column, its image), and "key",
 * which keeps the row chosen across refreshes. */
#import <AppKit/AppKit.h>

@interface ListPane : NSObject
@property (readonly) NSScrollView *view;
@property (readonly) NSTableView *table;
@property (nonatomic, copy) NSArray *rows;
/* Told (with the pane) when the chosen row changes. */
@property (weak) id target;
@property SEL action;
/* Told when a choice is made in a pop-up column: choiceColumn says which
 * column, choice the item's index, choiceRow the row it was made in. */
@property SEL choiceAction;
@property (readonly) NSString *choiceColumn;
@property (readonly) NSInteger choice;
@property (readonly) NSDictionary *choiceRow;
/* columns: @[ identifier, title, width ] each; "icon" is an image. A
 * fourth element, an array of titles, makes a pop-up column: in a row whose
 * "<identifier>Index" is a number, the pop-up shows that item and can be
 * changed; in other rows, the row's text shows as usual. */
- (instancetype)initWithFrame:(NSRect)frame columns:(NSArray *)columns autosave:(NSString *)name;
- (NSDictionary *)chosen;
/* Told (with the pane) when a row is double-clicked. */
@property SEL doubleAction;
/* The menu of the rows (the right button): the row under the pointer is
 * chosen first, so the menu's actions act on -chosen. */
- (void)setMenu:(NSMenu *)menu;
/* The chosen row as text, columns apart by tabs. */
- (NSString *)chosenText;
@end
