/* The words of WhiteGate's programs, in the person's language: _(@"English")
 * is looked up in the Localizable.strings of the bundle this code is built
 * into (an application, or the menu bar item inside Menu), as GNUstep
 * chooses it from the languages set for the person (NSLanguages). */
#import <Foundation/Foundation.h>

NSString *WGLocalized(NSString *english);
/* Whether the words are Japanese (the bundle's chosen localization). */
BOOL Japanese(void);

#undef _
#define _(X) WGLocalized(X)
