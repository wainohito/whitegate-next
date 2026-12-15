/* The list's cells: a name with its icon, the bar, the sparkline. Each
 * draws from its object value, a dictionary. */
#import <AppKit/AppKit.h>

/* @{ "text", "image" (NSImage or nil), "dim" (secondary text) } */
@interface IconTextCell : NSTextFieldCell
@end

/* @{ "rx", "tx", "scale", "thin" }: received then sent, end to end. */
@interface BarCell : NSCell
@end

/* @{ "points" ([[t, rx, tx]…]), "since", "until", "step" }, or a string
 * (an opened row's percentage). */
@interface SparkCell : NSTextFieldCell
@end
