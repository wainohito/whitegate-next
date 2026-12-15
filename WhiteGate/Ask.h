/* "Ask an AI" about a program, as WhiteGate Lite for macOS does it
 * (Ask.swift, AskSheet.swift): a question made from what WhiteGate saw,
 * which the person checks and may change, opened in a browser at the
 * service they choose; and the answer's Name:/About: part, pasted back,
 * kept by whitegated (SaveNote) and shown as that service's answer. */
#import <AppKit/AppKit.h>

@class WGDaemon;

@interface Ask : NSObject
/* The services: @[ name, URL ] each (a URL ending in "?q=" takes the
 * question; the others have it pasted). */
+ (NSArray *)services;
/* program: a record or socket of it; records: where it connected;
 * listening: where it waits. */
+ (NSString *)questionFor:(NSDictionary *)program records:(NSArray *)records listening:(NSArray *)listening;
/* Opens url in the browser: the one chosen before, else the system's;
 * when that does not work, asks which browser to use (and keeps it). */
+ (void)openURL:(NSURL *)url;
/* Asks which browser to use from now on. Whether one was chosen. */
+ (BOOL)chooseBrowser;
@end

/* The panel: one at a time for each program. */
@interface AskPanel : NSObject
+ (void)showFor:(NSDictionary *)program records:(NSArray *)records listening:(NSArray *)listening
         daemon:(WGDaemon *)daemon;
@end
