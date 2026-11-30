// Menu «Schermo» nella barra in alto della finestra del Thor (scrcpy, Apache 2.0).
// Caricato da Cartuccia nella SUA copia di scrcpy («Ayn Thor.app», cache dell'utente) con DYLD_INSERT_LIBRARIES:
// scrcpy non viene modificato. Le scelte vanno a Cartuccia con una notifica distribuita («com.senzanomenero.cartuccia.mirror»);
// lo stato arriva dalle variabili d'ambiente (a ogni cambio Cartuccia riapre lo schermo):
//   CARTUCCIA_LAYOUTS   «main=Schermo grande|small=Schermo piccolo|…»
//   CARTUCCIA_LAYOUT    disposizione attuale
//   CARTUCCIA_AUTO      «1» = c'è un gioco (si può tornare alla scelta automatica)
//   CARTUCCIA_REMEMBERED «1» = la disposizione è una scelta ricordata
//   CARTUCCIA_TOUCH     «1» = mouse come touch
//   CARTUCCIA_T_*       testi del menu nella lingua di Cartuccia
#import <AppKit/AppKit.h>
#include <unistd.h>

@interface CTMenuTarget : NSObject
- (void)pick:(NSMenuItem *)item;
@end

@implementation CTMenuTarget
- (void)pick:(NSMenuItem *)item {
    NSString *action = item.representedObject;
    if (!action) return;
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"com.senzanomenero.cartuccia.mirror"
                                                                   object:nil
                                                                 userInfo:@{@"action": action, @"pid": @(getpid())}
                                                       deliverImmediately:YES];
}
@end

static CTMenuTarget *target;

static NSMenuItem *entry(NSString *title, NSString *action, BOOL on, NSString *key) {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:title action:@selector(pick:) keyEquivalent:key ?: @""];
    i.target = target;
    i.representedObject = action;
    i.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    i.enabled = YES;
    return i;
}

static void install(void) {
    NSMenu *main = [NSApp mainMenu];
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    NSString *menuTitle = env[@"CARTUCCIA_T_MENU"] ?: @"Screen";
    if (!main || [main itemWithTitle:menuTitle]) return;
    NSString *cur = env[@"CARTUCCIA_LAYOUT"] ?: @"";
    BOOL hasGame = [env[@"CARTUCCIA_AUTO"] isEqual:@"1"];
    BOOL remembered = [env[@"CARTUCCIA_REMEMBERED"] isEqual:@"1"];
    BOOL touch = [env[@"CARTUCCIA_TOUCH"] isEqual:@"1"];

    NSMenu *m = [[NSMenu alloc] initWithTitle:menuTitle];
    m.autoenablesItems = NO;
    for (NSString *pair in [env[@"CARTUCCIA_LAYOUTS"] ?: @"" componentsSeparatedByString:@"|"]) {
        NSRange r = [pair rangeOfString:@"="];
        if (r.location == NSNotFound) continue;
        NSString *raw = [pair substringToIndex:r.location];
        NSString *title = [pair substringFromIndex:r.location + 1];
        [m addItem:entry(title, [@"layout:" stringByAppendingString:raw], [raw isEqual:cur], nil)];
    }
    [m addItem:[NSMenuItem separatorItem]];
    NSMenuItem *swap = entry(env[@"CARTUCCIA_T_SWAP"] ?: @"Switch Screen", @"swap", NO, @"s");
    swap.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    [m addItem:swap];
    if (hasGame) {
        NSMenuItem *a = entry(env[@"CARTUCCIA_T_AUTO"] ?: @"Automatic for This Game", @"auto", !remembered, nil);
        a.toolTip = env[@"CARTUCCIA_T_AUTOHELP"] ?: @"";
        [m addItem:a];
    }
    [m addItem:[NSMenuItem separatorItem]];
    [m addItem:entry(env[@"CARTUCCIA_T_TOUCH"] ?: @"Mouse as Touch", @"touch", touch, nil)];

    NSMenuItem *holder = [[NSMenuItem alloc] initWithTitle:menuTitle action:nil keyEquivalent:@""];
    holder.submenu = m;
    [main insertItem:holder atIndex:MIN((NSInteger)1, main.numberOfItems)];
}

__attribute__((constructor)) static void thorMenuInit(void) {
    target = [CTMenuTarget new];
    // SDL crea la barra dei menu all'avvio: si riprova per qualche secondo (e se la ricrea, si rimette il menu)
    for (int n = 1; n <= 30; n++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(n * 0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            install();
        });
    }
}
