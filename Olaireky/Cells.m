#import "Cells.h"
#import "Words.h"

@implementation IconTextCell

- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view
{
  NSDictionary *v = [self objectValue];
  if (![v isKindOfClass:[NSDictionary class]]) {
    [super drawWithFrame:frame inView:view];
    return;
  }
  NSImage *img = v[@"image"];
  NSRect r = frame;
  r.origin.x += 2;
  if ([img isKindOfClass:[NSImage class]]) {
    NSRect ir = NSMakeRect(r.origin.x, r.origin.y + (r.size.height - 16) / 2, 16, 16);
    [img drawInRect:ir fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
  }
  if (![v[@"noicon"] boolValue]) {
    r.origin.x += 20;
    r.size.width -= 22;
  }
  NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
  [ps setLineBreakMode:NSLineBreakByTruncatingTail];
  BOOL selected = [self isHighlighted];
  NSColor *color = selected ? [NSColor selectedTextColor]
                 : [v[@"dim"] boolValue] ? [NSColor darkGrayColor] : [NSColor textColor];
  NSDictionary *a = @{ NSFontAttributeName : [self font] ?: [NSFont systemFontOfSize:0],
                       NSForegroundColorAttributeName : color,
                       NSParagraphStyleAttributeName : ps };
  NSString *text = v[@"text"] ?: @"";
  NSSize sz = [text sizeWithAttributes:a];
  r.origin.y += (r.size.height - sz.height) / 2;
  r.size.height = sz.height;
  [text drawInRect:r withAttributes:a];
}

@end

@implementation BarCell

- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view
{
  NSDictionary *v = [self objectValue];
  if (![v isKindOfClass:[NSDictionary class]])
    return;
  long long scale = [Words num:v[@"scale"]];
  if (scale <= 0)
    return;
  long long rx = [Words num:v[@"rx"]], tx = [Words num:v[@"tx"]];
  CGFloat h = [v[@"thin"] boolValue] ? 6 : 9;
  NSRect track = NSMakeRect(NSMinX(frame) + 4, NSMidY(frame) - h / 2, NSWidth(frame) - 10, h);
  [[NSColor colorWithCalibratedWhite:[self isHighlighted] ? 1.0 : 0.0 alpha:[self isHighlighted] ? 0.8 : 0.12] set];
  NSRectFillUsingOperation(track, NSCompositeSourceOver);
  CGFloat r = rx > 0 ? MAX(1, NSWidth(track) * rx / scale) : 0;
  CGFloat t = tx > 0 ? MAX(1, NSWidth(track) * tx / scale) : 0;
  [RxColor() set];
  NSRectFill(NSMakeRect(NSMinX(track), NSMinY(track), MIN(r, NSWidth(track)), h));
  [TxColor() set];
  NSRectFill(NSMakeRect(NSMinX(track) + r, NSMinY(track), MIN(t, MAX(0, NSWidth(track) - r)), h));
}

@end

@implementation SparkCell

- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view
{
  NSDictionary *v = [self objectValue];
  if (![v isKindOfClass:[NSDictionary class]]) {
    [super drawWithFrame:frame inView:view];
    return;
  }
  long long since = [Words num:v[@"since"]], until = [Words num:v[@"until"]], step = [Words num:v[@"step"]];
  if (until <= since || step <= 0)
    return;
  NSRect box = NSInsetRect(frame, 4, 3);
  long long slots = MAX(1, (until - since + step - 1) / step);
  CGFloat w = NSWidth(box) / slots;
  long long top = 1;
  for (NSArray *p in v[@"points"])
    top = MAX(top, [Words num:p[1]] + [Words num:p[2]]);
  BOOL flipped = [view isFlipped];
  CGFloat base = flipped ? NSMaxY(box) : NSMinY(box);
  [[NSColor darkGrayColor] set];
  NSRectFill(NSMakeRect(NSMinX(box), flipped ? base - 1 : base, NSWidth(box), 1));
  [[RxColor() colorWithAlphaComponent:0.8] set];
  for (NSArray *p in v[@"points"]) {
    long long i = ([Words num:p[0]] - since) / step;
    if (i < 0 || i >= slots)
      continue;
    CGFloat hh = MAX(1, NSHeight(box) * ([Words num:p[1]] + [Words num:p[2]]) / top);
    NSRectFillUsingOperation(NSMakeRect(NSMinX(box) + i * w, flipped ? base - hh : base, MAX(1, w - 0.5), hh),
                             NSCompositeSourceOver);
  }
}

@end
