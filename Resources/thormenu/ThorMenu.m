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
//   CARTUCCIA_KEYMAP    «da:a,da:a» tasti del Mac trasformati nei tasti canonici (KeyboardControls.swift): i tasti
//                       scelti dall'utente diventano frecce/Z/X/A/S/Q/W/Invio/Maiusc destro prima che scrcpy li veda.
//                       Cambia A CALDO: Cartuccia manda la nuova mappa con «com.senzanomenero.cartuccia.keymap»
//                       (accettata solo se arriva dal processo che ha aperto questa finestra, il genitore).
//   CARTUCCIA_HIDE_DOCK «1» = nessuna icona nel Dock (policy «accessory»): solo per il SECONDO schermo, così nel Dock
//                       c'è una sola icona «Ayn Thor» (il primo schermo è un'app normale con la sua barra dei menu).
//   CARTUCCIA_PRIMARY   pid del primo schermo (solo nel secondo, «accessory»): appena il secondo diventa attivo (clic,
//                       ⌘Tab…) e nessun tasto del mouse è premuto, passa l'attivazione al primo. Così la barra dei menu
//                       è sempre quella completa del primo («Ayn Thor», «Schermo», «Finestra»), su qualsiasi monitor,
//                       e il Dock segue le regole del primo. I tocchi arrivano lo stesso (SDL_MOUSE_FOCUS_CLICKTHROUGH).
//   CARTUCCIA_SLOT      «a»/«b» solo nella disposizione «Libera» (finestre senza barra del titolo): posto della finestra;
//                       spostandola o ridimensionandola la nuova posizione va a Cartuccia («com.senzanomenero.cartuccia.frame»),
//                       che la riusa la volta dopo. Solo qui: voci «Schermo superiore/inferiore» (menu e Dock) e «Allinea…»;
//                       la finestra si sposta con ⌥ + trascinamento da qualsiasi punto (il clic non arriva al Thor), con
//                       la barra che compare in alto o con la cornice di 10 pt sui lati e sotto. I comandi «Allinea…»
//                       arrivano da Cartuccia con «com.senzanomenero.cartuccia.place» (posizione del contenuto).
//   CARTUCCIA_FRAME     posizione salvata della finestra in «Libera» (NSStringFromRect del contenuto), rimessa all'avvio.
//   CARTUCCIA_T_W_*     testi del menu dell'app e del menu «Finestra» di SDL (che li scrive in inglese).
//   CARTUCCIA_NO_WHEEL  «1» = scrcpy avviato con --mouse=disabled (tastiera o controller senza mouse come touch): gli
//                       eventi della rotella si scartano qui. scrcpy 5.0.1 li passa al gestore del mouse senza
//                       controllare che esista (`sc_input_manager_process_mouse_wheel` guarda solo la tastiera):
//                       puntatore nullo → crash (SIGSEGV) al primo giro di rotella.
//   (notifica «com.senzanomenero.cartuccia.power», solo da Cartuccia e solo per il pid indicato): conchiglia chiusa =
//                       ⌘O di scrcpy (schermi fisici del Thor spenti, lo stream continua), aperta = ⇧⌘O (ThorLid.swift),
//                       messi direttamente nella coda di SDL (funziona anche senza fuoco sulla finestra).
//   CARTUCCIA_OWNER     pid di Cartuccia: «com.senzanomenero.cartuccia.raise» (porta le finestre davanti senza fuoco)
//                       è accettata solo da lì.
//   CARTUCCIA_KEYS      «1» = tastiera come controller accesa: menu «Tastiera» → «Disattiva tastiera» (altrimenti «Attiva»).
//   CARTUCCIA_SCREENS   schermi aperti in questa sessione («top», «bottom» o «top,bottom»): voci «… a schermo intero».
//   (notifica «com.senzanomenero.cartuccia.fullscreen», solo da Cartuccia e solo per il pid indicato): la finestra va a
//                       schermo intero sul monitor indicato («display» = CGDirectDisplayID) oppure esce («exit», con la
//                       posizione da rimettere in «frame»). Lo schermo intero è quello di scrcpy (⌘F nella coda di SDL),
//                       così scrcpy sa sempre in che stato è.
// Secondo schermo («accessory»): le sue finestre NON attivano l'app al clic (`_setPreventsActivation:`): il tocco arriva
// lo stesso (click-through di SDL) e il primo resta l'app attiva. Prima il clic attivava il secondo, poi `followPrimary`
// ridava l'attivazione al primo e Cartuccia rialzava tutte le finestre: due cambi di app attiva e quattro riordini delle
// finestre a ogni tocco = il micro-lampo di tutti e due gli schermi.
// ⌘K («Modifica controlli…», menu «Tastiera» nella barra in alto) viene consumato qui: senza, SDL lo inoltrava anche al
// Thor come scorciatoia (Android apriva le impostazioni della tastiera fisica).
// Schermo intero: SDL può usare le opzioni «nascondi barra dei menu/Dock» (barra irraggiungibile): si sostituiscono
// con «a scomparsa», così la barra in alto si richiama portando il puntatore in cima.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <unistd.h>
#include <dlfcn.h>
#include <CoreGraphics/CoreGraphics.h>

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

// MARK: finestre del Thor

@interface CTHandleWindow : NSPanel
@end

/// Finestre di SDL (gli schermi del Thor): tutte quelle visibili a livello normale tranne la maniglia.
static NSArray<NSWindow *> *thorWindows(void) {
    NSMutableArray *a = [NSMutableArray array];
    for (NSWindow *w in NSApp.windows)
        if (![w isKindOfClass:[CTHandleWindow class]] && w.isVisible && w.level == NSNormalWindowLevel) [a addObject:w];
    return a;
}

static BOOL isFree(void) { return NSProcessInfo.processInfo.environment[@"CARTUCCIA_SLOT"].length > 0; }

static void post(NSString *action) {
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"com.senzanomenero.cartuccia.mirror"
                                                                   object:nil
                                                                 userInfo:@{@"action": action, @"pid": @(getpid())}
                                                       deliverImmediately:YES];
}

static NSMenuItem *entry(NSString *title, NSString *action, BOOL on, NSString *key) {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:title action:@selector(pick:) keyEquivalent:key ?: @""];
    i.target = target;
    i.representedObject = action;
    i.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    i.enabled = YES;
    return i;
}

/// Sottomenu «Schermo grande/piccolo a schermo intero»: i monitor collegati si rileggono a ogni apertura
/// (numero nell'ordine di macOS, il primo è quello con la barra dei menu, e nome vero), poi «Esci dallo schermo intero».
@interface CTMonitorMenu : NSMenu <NSMenuDelegate>
@property (copy) NSString *which;   // «top» / «bottom»
@end
@implementation CTMonitorMenu
- (void)menuNeedsUpdate:(NSMenu *)menu {
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    [menu removeAllItems];
    NSArray<NSScreen *> *screens = NSScreen.screens;
    for (NSUInteger i = 0; i < screens.count; i++) {
        NSNumber *n = screens[i].deviceDescription[@"NSScreenNumber"];
        if (![n isKindOfClass:[NSNumber class]]) continue;
        NSString *title = [NSString stringWithFormat:@"%@ %lu — %@", env[@"CARTUCCIA_T_MONITOR"] ?: @"Screen",
                           (unsigned long)(i + 1), screens[i].localizedName];
        [menu addItem:entry(title, [NSString stringWithFormat:@"fs:%@:%u", self.which, n.unsignedIntValue], NO, nil)];
    }
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItem:entry(env[@"CARTUCCIA_T_FSEXIT"] ?: @"Exit Full Screen", [NSString stringWithFormat:@"fs:%@:exit", self.which], NO, nil)];
}
@end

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
    NSArray *open = [env[@"CARTUCCIA_SCREENS"] ?: @"" componentsSeparatedByString:@","];
    BOOL anyFull = NO;
    for (NSString *which in @[@"top", @"bottom"]) {
        if (![open containsObject:which]) continue;
        if (!anyFull) { [m addItem:[NSMenuItem separatorItem]]; anyFull = YES; }
        NSString *t = [which isEqual:@"top"] ? (env[@"CARTUCCIA_T_FSBIG"] ?: @"Big Screen Full Screen")
                                             : (env[@"CARTUCCIA_T_FSSMALL"] ?: @"Small Screen Full Screen");
        CTMonitorMenu *sub = [[CTMonitorMenu alloc] initWithTitle:t];
        sub.which = which;
        sub.autoenablesItems = NO;
        sub.delegate = sub;
        NSMenuItem *holder = [[NSMenuItem alloc] initWithTitle:t action:nil keyEquivalent:@""];
        holder.submenu = sub;
        [m addItem:holder];
    }
    if (isFree()) {
        [m addItem:[NSMenuItem separatorItem]];
        [m addItem:entry(env[@"CARTUCCIA_T_ALIGNSTACK"] ?: @"Align Like the Thor", @"align:stack", NO, nil)];
        [m addItem:entry(env[@"CARTUCCIA_T_ALIGNSIDE"] ?: @"Side by Side", @"align:side", NO, nil)];
        [m addItem:[NSMenuItem separatorItem]];
        [m addItem:entry(env[@"CARTUCCIA_T_TOP"] ?: @"Top Screen", @"bring:top", NO, nil)];
        [m addItem:entry(env[@"CARTUCCIA_T_BOTTOM"] ?: @"Bottom Screen", @"bring:bottom", NO, nil)];
    }

    NSMenuItem *holder = [[NSMenuItem alloc] initWithTitle:menuTitle action:nil keyEquivalent:@""];
    holder.submenu = m;
    [main insertItem:holder atIndex:MIN((NSInteger)1, main.numberOfItems)];

    // «Tastiera» di primo livello, subito dopo «Schermo»: accende/spegne la tastiera come controller (Cartuccia riapre
    // lo schermo con i nuovi argomenti di scrcpy, quindi l'etichetta è sempre quella giusta) e «Modifica controlli…»
    // (⌘K, gestito in `ctNextEvent`) apre il pannello sopra lo schermo del Thor.
    NSString *keyTitle = env[@"CARTUCCIA_T_KEYMENU"] ?: @"Keyboard";
    NSMenu *k = [[NSMenu alloc] initWithTitle:keyTitle];
    k.autoenablesItems = NO;
    BOOL keysOn = [env[@"CARTUCCIA_KEYS"] isEqual:@"1"];
    [k addItem:entry(keysOn ? (env[@"CARTUCCIA_T_KEYSOFF"] ?: @"Turn Keyboard Off") : (env[@"CARTUCCIA_T_KEYSON"] ?: @"Turn Keyboard On"),
                     @"keys:toggle", NO, nil)];
    NSMenuItem *keys = entry(env[@"CARTUCCIA_T_KEYEDIT"] ?: @"Edit Controls…", @"keyboard", NO, @"k");
    keys.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    [k addItem:keys];
    NSMenuItem *keyHolder = [[NSMenuItem alloc] initWithTitle:keyTitle action:nil keyEquivalent:@""];
    keyHolder.submenu = k;
    [main insertItem:keyHolder atIndex:MIN([main indexOfItem:holder] + 1, main.numberOfItems)];
}

// MARK: menu dell'app e «Finestra» di SDL nella lingua di Cartuccia

/// SDL scrive i suoi menu in inglese: si rinominano per azione (mai per titolo, che cambia tra le versioni).
static void localizeMenus(void) {
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    NSMenu *main = [NSApp mainMenu];
    if (!main || !env[@"CARTUCCIA_T_W_WINDOW"]) return;
    NSDictionary<NSString *, NSString *> *byAction = @{
        @"orderFrontStandardAboutPanel:": env[@"CARTUCCIA_T_W_ABOUT"] ?: @"",
        @"hide:": env[@"CARTUCCIA_T_W_HIDE"] ?: @"",
        @"hideOtherApplications:": env[@"CARTUCCIA_T_W_HIDEOTHERS"] ?: @"",
        @"unhideAllApplications:": env[@"CARTUCCIA_T_W_SHOWALL"] ?: @"",
        @"terminate:": env[@"CARTUCCIA_T_W_QUIT"] ?: @"",
        @"performClose:": env[@"CARTUCCIA_T_W_CLOSE"] ?: @"",
        @"performMiniaturize:": env[@"CARTUCCIA_T_W_MINIMIZE"] ?: @"",
        @"performZoom:": env[@"CARTUCCIA_T_W_ZOOM"] ?: @"",
        @"toggleFullScreen:": env[@"CARTUCCIA_T_W_FULLSCREEN"] ?: @"",
        @"arrangeInFront:": env[@"CARTUCCIA_T_W_FRONT"] ?: @"",
    };
    for (NSMenuItem *top in main.itemArray) {
        if (top.submenu && top.submenu == NSApp.windowsMenu) {
            top.title = env[@"CARTUCCIA_T_W_WINDOW"];
            top.submenu.title = env[@"CARTUCCIA_T_W_WINDOW"];
        }
        for (NSMenuItem *i in top.submenu.itemArray) {
            if (!i.action) continue;
            NSString *t = byAction[NSStringFromSelector(i.action)];
            if (t.length && ![i.title isEqual:t]) i.title = t;
        }
    }
}

// MARK: menu del Dock (tasto destro sull'icona «Ayn Thor»)

static NSMenu *dockMenu(id self, SEL _cmd, NSApplication *sender) {
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    NSMenu *m = [[NSMenu alloc] initWithTitle:@""];
    m.autoenablesItems = NO;
    if (isFree()) {
        [m addItem:entry(env[@"CARTUCCIA_T_TOP"] ?: @"Top Screen", @"bring:top", NO, nil)];
        [m addItem:entry(env[@"CARTUCCIA_T_BOTTOM"] ?: @"Bottom Screen", @"bring:bottom", NO, nil)];
        [m addItem:[NSMenuItem separatorItem]];
    }
    [m addItem:entry(env[@"CARTUCCIA_T_SWAP"] ?: @"Switch Screen", @"swap", NO, nil)];
    [m addItem:entry(env[@"CARTUCCIA_T_KEYEDIT"] ?: @"Edit Controls…", @"keyboard", NO, nil)];
    return m;
}

/// Il delegato è quello di SDL: gli si aggiunge (una volta) il metodo del menu del Dock.
static void installDockMenu(void) {
    static BOOL done;
    id d = NSApp.delegate;
    if (done || !d) return;
    SEL sel = @selector(applicationDockMenu:);
    Class c = [d class];
    if (!class_addMethod(c, sel, (IMP)dockMenu, "@@:@")) {
        Method mm = class_getInstanceMethod(c, sel);
        if (mm) method_setImplementation(mm, (IMP)dockMenu);
    }
    done = YES;
}

// MARK: finestre davanti senza fuoco (chiesto da Cartuccia quando una delle due finestre del Thor si attiva)

static void installRaise(void) {
    int owner = [NSProcessInfo.processInfo.environment[@"CARTUCCIA_OWNER"] intValue];
    [[NSDistributedNotificationCenter defaultCenter] addObserverForName:@"com.senzanomenero.cartuccia.raise" object:nil
        queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
        NSNumber *from = n.userInfo[@"owner"];
        if (![from isKindOfClass:[NSNumber class]] || owner == 0 || from.intValue != owner) return;
        NSNumber *only = n.userInfo[@"pid"];   // «pid» = solo le finestre di quel processo
        if ([only isKindOfClass:[NSNumber class]] && only.intValue != getpid()) return;
        for (NSWindow *w in thorWindows()) [w orderFrontRegardless];
    }];
}

// MARK: tastiera come controller

static NSDictionary<NSNumber *, NSNumber *> *keymap;   // nil = tasti come sono
static IMP originalNextEvent;
static BOOL dropWheel;   // CARTUCCIA_NO_WHEEL

/// Evento con il tasto canonico al posto di quello premuto. I tasti modificatori (Maiusc) diventano «flags changed».
static NSEvent *remapped(NSEvent *e, unsigned short to) {
    BOOL down = e.type == NSEventTypeKeyDown;
    CGEventRef cg = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)to, down);
    if (!cg) return e;
    if (to == 56 || to == 60) {
        CGEventSetType(cg, kCGEventFlagsChanged);
        CGEventSetFlags(cg, down ? kCGEventFlagMaskShift : 0);
    } else {
        CGEventSetFlags(cg, 0);
    }
    NSEvent *n = [NSEvent eventWithCGEvent:cg];
    CFRelease(cg);
    return n ?: e;
}

/// ⌘K = «Tastiera…»: si apre il pannello e il tasto NON prosegue (SDL lo manderebbe anche al Thor).
/// Vale per la pressione e per il rilascio di K con ⌘ (solo ⌘: con altri modificatori resta a SDL).
static BOOL consumeShortcut(NSEvent *e) {
    if (e.type != NSEventTypeKeyDown && e.type != NSEventTypeKeyUp) return NO;
    NSEventModifierFlags f = e.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask
        & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagShift);
    if (f != NSEventModifierFlagCommand || ![e.charactersIgnoringModifiers.lowercaseString isEqual:@"k"]) return NO;
    if (e.type == NSEventTypeKeyDown && !e.isARepeat) post(@"keyboard");
    return YES;
}

/// «Libera»: ⌥ + clic in qualsiasi punto della finestra = trascinare la finestra (il clic non arriva al Thor).
static BOOL optionDrag(NSEvent *e) {
    if (e.type != NSEventTypeLeftMouseDown || !isFree()) return NO;
    NSEventModifierFlags f = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption);
    if (f != NSEventModifierFlagOption || !e.window || ![thorWindows() containsObject:e.window]) return NO;
    [e.window performWindowDragWithEvent:e];
    return YES;
}

/// Gli eventi si trasformano appena escono dalla coda, prima di arrivare a SDL (che li legge da qui).
/// Quelli consumati (rotella senza mouse, ⌘K, ⌥ + trascinamento) si saltano passando subito al successivo già in coda.
static NSEvent *ctNextEvent(id self, SEL _cmd, NSEventMask mask, NSDate *until, NSRunLoopMode mode, BOOL dequeue) {
    for (;;) {
        NSEvent *e = ((NSEvent *(*)(id, SEL, NSEventMask, NSDate *, NSRunLoopMode, BOOL))originalNextEvent)(self, _cmd, mask, until, mode, dequeue);
        if (!e || !dequeue) return e;
        // rotella senza gestore del mouse in scrcpy: scartata
        if ((dropWheel && e.type == NSEventTypeScrollWheel) || consumeShortcut(e) || optionDrag(e)) {
            until = [NSDate distantPast];
            continue;
        }
        if (e.type != NSEventTypeKeyDown && e.type != NSEventTypeKeyUp) return e;
        if (e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption)) return e;  // scorciatoie
        NSNumber *to = keymap[@(e.keyCode)];
        if (!to) return e;
        if (e.type == NSEventTypeKeyDown && e.isARepeat) { until = [NSDate distantPast]; continue; }   // un pulsante tenuto premuto non si ripete
        return remapped(e, to.unsignedShortValue);
    }
}

static NSDictionary<NSNumber *, NSNumber *> *parseKeymap(NSString *raw) {
    if (raw.length == 0) return nil;
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    for (NSString *pair in [raw componentsSeparatedByString:@","]) {
        NSArray *p = [pair componentsSeparatedByString:@":"];
        if (p.count != 2) continue;
        int a = [p[0] intValue], b = [p[1] intValue];
        if (a < 0 || a > 127 || b < 0 || b > 127) continue;
        m[@(a)] = @(b);
    }
    return m.count ? m : nil;
}

/// Il filtro degli eventi si installa sempre (senza mappa lascia passare tutto): così la mappa può arrivare dopo.
static void installKeymap(void) {
    keymap = parseKeymap(NSProcessInfo.processInfo.environment[@"CARTUCCIA_KEYMAP"]);
    dropWheel = [NSProcessInfo.processInfo.environment[@"CARTUCCIA_NO_WHEEL"] isEqual:@"1"];
    Method method = class_getInstanceMethod([NSApplication class], @selector(nextEventMatchingMask:untilDate:inMode:dequeue:));
    if (method) originalNextEvent = method_setImplementation(method, (IMP)ctNextEvent);
    [[NSDistributedNotificationCenter defaultCenter] addObserverForName:@"com.senzanomenero.cartuccia.keymap" object:nil
        queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
        NSNumber *owner = n.userInfo[@"owner"];
        if (![owner isKindOfClass:[NSNumber class]] || owner.intValue != getppid()) return;   // solo da Cartuccia
        id raw = n.userInfo[@"keymap"];
        keymap = [raw isKindOfClass:[NSString class]] ? parseKeymap(raw) : nil;
    }];
}

// MARK: Dock e barra dei menu a schermo intero

static BOOL hideDock;
static NSApplicationPresentationOptions softened(NSApplicationPresentationOptions o);

static void enforcePolicy(void) {
    if (hideDock && NSApp && NSApp.activationPolicy != NSApplicationActivationPolicyAccessory)
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
}

/// «Nascondi» → «a scomparsa»: la barra dei menu resta raggiungibile col puntatore in alto.
static void fixPresentation(void) {
    if (!NSApp) return;
    NSApplicationPresentationOptions o = NSApp.presentationOptions;
    if (!(o & (NSApplicationPresentationHideMenuBar | NSApplicationPresentationHideDock))) return;
    @try { NSApp.presentationOptions = softened(o); } @catch (NSException *e) {}
}

/// SDL decide le opzioni dello schermo intero anche dal delegato della finestra
/// (`window:willUseFullScreenPresentationOptions:`): lì «nascondi» diventa «a scomparsa».
static NSApplicationPresentationOptions softened(NSApplicationPresentationOptions o) {
    if (o & NSApplicationPresentationHideMenuBar) { o &= ~NSApplicationPresentationHideMenuBar; o |= NSApplicationPresentationAutoHideMenuBar; }
    if (o & NSApplicationPresentationHideDock) { o &= ~NSApplicationPresentationHideDock; o |= NSApplicationPresentationAutoHideDock; }
    if ((o & NSApplicationPresentationAutoHideMenuBar) && !(o & NSApplicationPresentationAutoHideDock)) o |= NSApplicationPresentationAutoHideDock;
    o &= ~(NSApplicationPresentationDisableProcessSwitching | NSApplicationPresentationDisableAppleMenu);
    return o;
}

static IMP originalWillUse;
static NSApplicationPresentationOptions ctWillUse(id self, SEL _cmd, NSWindow *w, NSApplicationPresentationOptions proposed) {
    NSApplicationPresentationOptions o = originalWillUse
        ? ((NSApplicationPresentationOptions (*)(id, SEL, NSWindow *, NSApplicationPresentationOptions))originalWillUse)(self, _cmd, w, proposed)
        : proposed;
    return softened(o);
}

static void patchFullScreenOptions(void) {
    static NSMutableSet *done;
    if (!done) done = [NSMutableSet set];
    SEL sel = @selector(window:willUseFullScreenPresentationOptions:);
    for (NSWindow *w in NSApp.windows) {
        id d = w.delegate;
        if (!d) continue;
        Class c = [d class];
        NSString *name = NSStringFromClass(c);
        if ([done containsObject:name]) continue;
        [done addObject:name];
        Method m = class_getInstanceMethod(c, sel);
        if (m) { if (!originalWillUse) originalWillUse = method_setImplementation(m, (IMP)ctWillUse); }
        else class_addMethod(c, sel, (IMP)ctWillUse, "Q@:@Q");
    }
}

// MARK: secondo schermo («accessory») → il primo schermo resta sempre l'app attiva

/// Il secondo schermo non ha barra dei menu (app «accessory»): appena diventa attivo passa l'attivazione al primo,
/// che ha la barra completa e l'icona nel Dock. Mai con un tasto del mouse premuto (tocco o trascinamento in corso):
/// si aspetta il rilascio. La finestra di questo schermo resta sopra (livello normale, senza fuoco).
/// Nessun bordo dello schermo viene intercettato: barra dei menu e Dock si richiamano come in ogni app.
static BOOL isFull(NSWindow *w);

static void followPrimary(void) {
    int primary = [NSProcessInfo.processInfo.environment[@"CARTUCCIA_PRIMARY"] intValue];
    if (!hideDock || primary <= 0) return;
    [NSTimer scheduledTimerWithTimeInterval:0.15 repeats:YES block:^(NSTimer *t) {
        if (!NSApp.isActive || [NSEvent pressedMouseButtons] != 0) return;
        // a schermo intero (Space proprio) attivare il primo farebbe cambiare Space: si resta qui
        for (NSWindow *w in thorWindows()) if (isFull(w)) return;
        NSRunningApplication *a = [NSRunningApplication runningApplicationWithProcessIdentifier:primary];
        if (!a || a.terminated) { [t invalidate]; return; }
        // macOS 14: attivazione «cooperativa», chi è attivo cede il posto e poi attiva l'altro
        SEL yield = NSSelectorFromString(@"yieldActivationToApplication:");
        if ([NSApp respondsToSelector:yield]) {
            ((void (*)(id, SEL, id))[NSApp methodForSelector:yield])(NSApp, yield, a);
        }
        [a activateWithOptions:NSApplicationActivateAllWindows];
        for (NSNumber *d in @[@0.0, @0.12, @0.35, @0.8]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                for (NSWindow *w in thorWindows()) [w orderFrontRegardless];
            });
        }
    }];
}

/// Secondo schermo: il clic sulle sue finestre non attiva l'app (vedi in cima). Riapplicato a ogni giro (finestre nuove).
static void preventActivation(void) {
    if (!hideDock) return;
    SEL sel = NSSelectorFromString(@"_setPreventsActivation:");
    SEL get = NSSelectorFromString(@"_preventsActivation");
    for (NSWindow *w in thorWindows()) {
        if (![w respondsToSelector:sel]) return;
        if ([w respondsToSelector:get] && ((BOOL (*)(id, SEL))[w methodForSelector:get])(w, get)) continue;
        ((void (*)(id, SEL, BOOL))[w methodForSelector:sel])(w, sel, YES);
    }
}

// MARK: disposizione «Libera»: la posizione delle finestre va a Cartuccia

/// Durante un passaggio a schermo intero (o il ritorno) la posizione non si manda a Cartuccia: resta quella di «Libera».
static BOOL fsBusy;

/// Posizione salvata da Cartuccia (contenuto della finestra, coordinate di AppKit): rimessa UNA volta appena la
/// finestra di SDL compare, così non dipende da come SDL interpreta --window-x/--window-y con la barra del titolo.
static void restoreFrame(void) {
    static BOOL done;
    NSString *raw = NSProcessInfo.processInfo.environment[@"CARTUCCIA_FRAME"];
    if (done || raw.length == 0) return;
    NSWindow *w = thorWindows().firstObject;
    if (!w || (w.styleMask & NSWindowStyleMaskFullScreen)) return;
    NSRect r = NSRectFromString(raw);
    if (r.size.width < 80 || r.size.height < 80) { done = YES; return; }
    done = YES;
    [w setFrame:[w frameRectForContentRect:r] display:YES];
}

static void reportFrames(void) {
    NSString *slot = NSProcessInfo.processInfo.environment[@"CARTUCCIA_SLOT"];
    if (slot.length == 0) return;
    void (^send)(NSNotification *) = ^(NSNotification *n) {
        NSWindow *w = n.object;
        if (![w isKindOfClass:[NSWindow class]] || [w isKindOfClass:[CTHandleWindow class]] || !w.isVisible || w.level != NSNormalWindowLevel) return;
        if (fsBusy || isFull(w)) return;
        NSRect r = [w contentRectForFrameRect:w.frame];
        [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"com.senzanomenero.cartuccia.frame"
            object:nil userInfo:@{@"pid": @(getpid()), @"slot": slot, @"frame": NSStringFromRect(r)} deliverImmediately:YES];
    };
    for (NSString *name in @[NSWindowDidMoveNotification, NSWindowDidEndLiveResizeNotification, NSWindowDidResizeNotification]) {
        [[NSNotificationCenter defaultCenter] addObserverForName:name object:nil queue:[NSOperationQueue mainQueue] usingBlock:send];
    }
}

/// «Allinea come il Thor» / «Affianca orizzontalmente»: Cartuccia manda la nuova posizione del contenuto per questo
/// processo (accettata solo da Cartuccia). La finestra poi la rimanda come «frame» e resta ricordata.
static void installPlace(void) {
    if (!isFree()) return;
    int owner = [NSProcessInfo.processInfo.environment[@"CARTUCCIA_OWNER"] intValue];
    [[NSDistributedNotificationCenter defaultCenter] addObserverForName:@"com.senzanomenero.cartuccia.place" object:nil
        queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
        NSNumber *from = n.userInfo[@"owner"], *pid = n.userInfo[@"pid"];
        NSString *raw = n.userInfo[@"frame"];
        if (![from isKindOfClass:[NSNumber class]] || owner == 0 || from.intValue != owner) return;
        if (![pid isKindOfClass:[NSNumber class]] || pid.intValue != getpid() || ![raw isKindOfClass:[NSString class]]) return;
        NSRect r = NSRectFromString(raw);
        NSWindow *w = thorWindows().firstObject;
        if (!w || r.size.width < 80 || r.size.height < 80) return;
        [w setFrame:[w frameRectForContentRect:r] display:YES animate:YES];
        [w orderFrontRegardless];
    }];
}

// MARK: prese per spostare le finestre senza barra del titolo («Libera»)
//
// - maniglia in alto (34 pt, compatta: 30% della finestra tra 150 e 180 pt, centrata) che compare solo quando il
//   puntatore entra nella fascia CENTRALE dei primi 40 pt: agli angoli alti il bordo resta libero (swipe della tendina
//   di Android, pulsanti delle app);
// - cornice di 10 pt su lati e bordo inferiore (6 pt fuori dalla finestra e 4 dentro: quasi nessun tocco perso),
//   sempre presente e invisibile finché il puntatore non ci passa sopra;
// - ⌥ + trascinamento da qualsiasi punto (`optionDrag`).
// Ogni presa è una finestra figlia: si muove con la finestra e il clic su di essa non arriva al Thor.

@interface CTGripView : NSView
@property BOOL bar;     // YES = barra in alto con la pillola; NO = bordo della cornice
@property BOOL hover;
@end
@implementation CTGripView
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)drawRect:(NSRect)r {
    NSRect b = NSInsetRect(self.bounds, 0.5, 0.5);
    if (self.bar) {
        CGFloat rad = MIN(10, b.size.height / 2);
        [[NSColor colorWithWhite:0.06 alpha:self.hover ? 0.72 : 0.58] setFill];
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:b xRadius:rad yRadius:rad];
        [p fill];
        [[NSColor colorWithWhite:1 alpha:0.14] setStroke];
        p.lineWidth = 1; [p stroke];
        NSRect pill = NSMakeRect(NSMidX(b) - 28, NSMidY(b) - 3, 56, 6);
        [[NSColor colorWithWhite:1 alpha:self.hover ? 1 : 0.85] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:pill xRadius:3 yRadius:3] fill];
    } else {
        // quasi trasparente (con alfa 0 macOS farebbe passare il clic alla finestra sotto); al passaggio si vede
        [[NSColor colorWithWhite:1 alpha:self.hover ? 0.28 : 0.012] setFill];
        CGFloat rad = MIN(b.size.width, b.size.height) / 2;
        [[NSBezierPath bezierPathWithRoundedRect:b xRadius:rad yRadius:rad] fill];
    }
}
- (void)updateTrackingAreas {
    for (NSTrackingArea *t in self.trackingAreas) [self removeTrackingArea:t];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
        options:NSTrackingMouseEnteredAndExited | NSTrackingCursorUpdate | NSTrackingActiveAlways | NSTrackingInVisibleRect
        owner:self userInfo:nil]];
}
- (void)cursorUpdate:(NSEvent *)e { [[NSCursor openHandCursor] set]; }
- (void)mouseEntered:(NSEvent *)e { self.hover = YES; [self setNeedsDisplay:YES]; [[NSCursor openHandCursor] set]; }
- (void)mouseExited:(NSEvent *)e { self.hover = NO; [self setNeedsDisplay:YES]; [[NSCursor arrowCursor] set]; }
- (void)mouseDown:(NSEvent *)e {
    [[NSCursor closedHandCursor] set];
    [self.window.parentWindow performWindowDragWithEvent:e];
    [[NSCursor openHandCursor] set];
}
@end

@implementation CTHandleWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

static CTHandleWindow *makeGrip(BOOL bar) {
    CTHandleWindow *g = [[CTHandleWindow alloc] initWithContentRect:NSMakeRect(0, 0, 10, 10)
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    g.opaque = NO;
    g.backgroundColor = NSColor.clearColor;
    g.hasShadow = NO;
    g.releasedWhenClosed = NO;
    g.hidesOnDeactivate = NO;
    g.excludedFromWindowsMenu = YES;
    CTGripView *v = [[CTGripView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    v.bar = bar;
    v.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    g.contentView = v;
    return g;
}

static CTHandleWindow *handle;
static NSArray<CTHandleWindow *> *edges;   // sinistra, destra, sotto

/// Presa sempre agganciata come finestra figlia (si muove con la finestra) e sempre in ordine: si mostra e si nasconde
/// solo con l'opacità e `ignoresMouseEvents` (trasparente ai clic quando è nascosta). Niente `orderOut`: staccava la
/// figlia dalla finestra e le dissolvenze sovrapposte la lasciavano nascosta per sempre.
static void place(CTHandleWindow *g, NSWindow *w, NSRect f, BOOL show, BOOL hover) {
    if (g.parentWindow != w) { [g.parentWindow removeChildWindow:g]; [w addChildWindow:g ordered:NSWindowAbove]; }
    if (!g.isVisible) [g orderFront:nil];
    if (!NSEqualRects(g.frame, f)) [g setFrame:f display:YES];
    g.ignoresMouseEvents = !show;
    CGFloat alpha = show ? 1 : 0;
    if (fabs(g.alphaValue - alpha) > 0.01) g.alphaValue += (alpha - g.alphaValue) * (show ? 0.5 : 0.35);
    if (fabs(g.alphaValue - alpha) <= 0.02) g.alphaValue = alpha;
    CTGripView *v = (CTGripView *)g.contentView;
    if (v.hover != hover) { v.hover = hover; [v setNeedsDisplay:YES]; }
}

static void hideGrip(CTHandleWindow *g) {
    if (!g) return;
    g.ignoresMouseEvents = YES;
    g.alphaValue = 0;
}

/// Ogni 60 ms (anche durante trascinamenti e menu: modi «comuni» del run loop) lo stato si ricalcola da zero dalla
/// posizione del puntatore e dal riquadro ATTUALE della finestra: non può restare incastrato.
static void installHandle(void) {
    if (!isFree()) return;
    static NSTimeInterval since;
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.06 repeats:YES block:^(NSTimer *t) {
        NSWindow *w = thorWindows().firstObject;
        BOOL ok = w && w.isVisible && !w.isMiniaturized && !(w.styleMask & NSWindowStyleMaskFullScreen);
        if (!handle) handle = makeGrip(YES);
        if (!edges) edges = @[makeGrip(NO), makeGrip(NO), makeGrip(NO)];
        if (!ok) { hideGrip(handle); for (CTHandleWindow *g in edges) hideGrip(g); return; }
        BOOL pressed = [NSEvent pressedMouseButtons] != 0;
        NSPoint p = [NSEvent mouseLocation];
        NSRect f = w.frame;
        // cornice: 10 pt (6 fuori, 4 dentro) su lati e sotto, sempre afferrabile; visibile solo col puntatore sopra
        CGFloat out = 6, band = 10, top = 40;
        NSRect er[3] = {
            NSMakeRect(NSMinX(f) - out, NSMinY(f) - out, band, NSHeight(f) - top + out),
            NSMakeRect(NSMaxX(f) - band + out, NSMinY(f) - out, band, NSHeight(f) - top + out),
            NSMakeRect(NSMinX(f) - out, NSMinY(f) - out, NSWidth(f) + 2 * out, band),
        };
        for (int i = 0; i < 3; i++) {
            // la cornice resta sempre «presente» ai clic (quasi trasparente: vedi CTGripView); si illumina sopra
            CTHandleWindow *g = edges[i];
            if (g.parentWindow != w) { [g.parentWindow removeChildWindow:g]; [w addChildWindow:g ordered:NSWindowAbove]; }
            if (!g.isVisible) [g orderFront:nil];
            if (!pressed && !NSEqualRects(g.frame, er[i])) [g setFrame:er[i] display:YES];
            g.ignoresMouseEvents = NO;
            g.alphaValue = 1;
            CTGripView *v = (CTGripView *)g.contentView;
            BOOL over = NSPointInRect(p, g.frame);
            if (v.hover != over) { v.hover = over; [v setNeedsDisplay:YES]; }
        }
        // maniglia in alto: puntatore nella fascia centrale dei primi 40 pt per un attimo (non lampeggia passandoci
        // sopra di corsa); a sinistra e a destra di quella fascia non compare e non intercetta nulla
        CGFloat width = MIN(NSWidth(f) - 16, MAX(150, MIN(180, NSWidth(f) * 0.3)));
        NSRect bar = NSMakeRect(NSMidX(f) - width / 2, NSMaxY(f) - 34 - 4, width, 34);
        NSRect strip = NSMakeRect(NSMidX(f) - width / 2 - 12, NSMaxY(f) - top, width + 24, top);
        BOOL onBar = handle.alphaValue > 0.5 && NSPointInRect(p, NSInsetRect(bar, -8, -8));
        BOOL inStrip = NSPointInRect(p, strip);
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (!inStrip) since = 0; else if (since == 0) since = now;
        // durante un tocco (tasto premuto fuori dalla barra) non compare; mentre si trascina dalla barra resta
        BOOL want = onBar || (inStrip && !pressed && now - since > 0.1);
        place(handle, w, pressed ? handle.frame : bar, want, onBar && NSPointInRect(p, bar));
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
}

// MARK: schermi fisici del Thor (conchiglia)

/// Evento di tastiera di SDL 3 (SDL_events.h, SDL_KeyboardEvent), dentro l'unione SDL_Event da 128 byte.
typedef struct {
    uint32_t type, reserved;
    uint64_t timestamp;
    uint32_t windowID, which;
    int32_t scancode;
    uint32_t key;
    uint16_t mod, raw;
    bool down, repeat;
} CTSDLKey;
typedef union { CTSDLKey key; uint8_t padding[128]; } CTSDLEvent;

/// Conchiglia chiusa/aperta (da Cartuccia, solo nel processo indicato): comando di scrcpy «schermi del dispositivo
/// spenti, trasmissione attiva» (⌘O) o riaccesi (⇧⌘O). L'evento va DIRETTAMENTE nella coda di SDL (`SDL_PushEvent`):
/// un tasto simulato con NSEvent veniva scartato da SDL quando la finestra non aveva il fuoco (conchiglia chiusa =
/// nessuno sta usando il Mac su quella finestra). scrcpy legge la scorciatoia dal campo `mod` dell'evento.
static const uint16_t kLGUI = 0x0400, kLSHIFT = 0x0001;   // SDL_KMOD_LGUI, SDL_KMOD_LSHIFT

/// Scorciatoia di scrcpy (⌘ + lettera) messa nella coda di SDL: pressione e rilascio.
static BOOL pushShortcut(int32_t scancode, uint32_t key, uint16_t mod) {
    static int (*push)(CTSDLEvent *);
    if (!push) push = (int (*)(CTSDLEvent *))dlsym(RTLD_DEFAULT, "SDL_PushEvent");
    if (!push) return NO;
    BOOL ok = YES;
    for (int i = 0; i < 2; i++) {
        CTSDLEvent e;
        memset(&e, 0, sizeof e);
        e.key.type = i == 0 ? 0x300 : 0x301;          // SDL_EVENT_KEY_DOWN / UP
        e.key.scancode = scancode;
        e.key.key = key;
        e.key.mod = mod;
        e.key.down = i == 0;
        ok &= push(&e) != 0;
    }
    return ok;
}

static BOOL pushPowerShortcut(BOOL on) {
    return pushShortcut(18, 'o', on ? (kLGUI | kLSHIFT) : kLGUI);   // SDL_SCANCODE_O, SDLK_O
}

static void installPower(void) {
    int owner = [NSProcessInfo.processInfo.environment[@"CARTUCCIA_OWNER"] intValue];
    [[NSDistributedNotificationCenter defaultCenter] addObserverForName:@"com.senzanomenero.cartuccia.power" object:nil
        queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
        NSNumber *from = n.userInfo[@"owner"], *pid = n.userInfo[@"pid"], *on = n.userInfo[@"on"];
        if (![from isKindOfClass:[NSNumber class]] || owner == 0 || from.intValue != owner) return;
        if (![pid isKindOfClass:[NSNumber class]] || pid.intValue != getpid() || ![on isKindOfClass:[NSNumber class]]) return;
        pushPowerShortcut(on.boolValue);
    }];
}

// MARK: schermo intero su un monitor scelto

/// A schermo intero: Space proprio (stile di AppKit) o schermo intero «finto» di SDL (finestra grande quanto il monitor).
static BOOL isFull(NSWindow *w) {
    if (w.styleMask & NSWindowStyleMaskFullScreen) return YES;
    return w.screen && NSEqualRects(w.frame, w.screen.frame);
}

/// ⌘F di scrcpy (schermo intero sì/no): lo stato lo tiene scrcpy, che così resta coerente con ⌘F dell'utente.
static void toggleFullScreen(void) { pushShortcut(9, 'f', kLGUI); }   // SDL_SCANCODE_F, SDLK_F

/// Aspetta (al massimo 4 s) che la finestra sia o non sia a schermo intero, poi `then` (con YES se ci è arrivata).
static void whenFull(NSWindow *w, BOOL want, int tries, void (^then)(BOOL)) {
    if (isFull(w) == want || tries <= 0) { then(isFull(w) == want); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        fixPresentation();
        whenFull(w, want, tries - 1, then);
    });
}

static NSRect beforeFull;   // ultima posizione in finestra (per l'uscita senza posizione da Cartuccia)

static void enterFull(NSWindow *w, NSScreen *target) {
    fsBusy = YES;
    void (^go)(BOOL) = ^(BOOL out) {
        // la finestra si porta prima sul monitor scelto (scrcpy va a schermo intero dove si trova la finestra)
        NSRect vf = target.visibleFrame;
        NSSize s = w.frame.size;
        CGFloat k = MIN(1, MIN(vf.size.width * 0.8 / MAX(1, s.width), vf.size.height * 0.8 / MAX(1, s.height)));
        s = NSMakeSize(floor(s.width * k), floor(s.height * k));
        [w setFrame:NSMakeRect(NSMidX(vf) - s.width / 2, NSMidY(vf) - s.height / 2, s.width, s.height) display:NO];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            toggleFullScreen();
            whenFull(w, YES, 40, ^(BOOL ok) { if (!ok) fsBusy = NO; fixPresentation(); });
        });
    };
    if (isFull(w)) { toggleFullScreen(); whenFull(w, NO, 40, go); }
    else { beforeFull = w.frame; go(YES); }
}

static void exitFull(NSWindow *w, NSString *rawFrame) {
    NSRect content = rawFrame.length ? NSRectFromString(rawFrame) : NSZeroRect;
    void (^back)(BOOL) = ^(BOOL out) {
        if (content.size.width >= 80 && content.size.height >= 80) [w setFrame:[w frameRectForContentRect:content] display:YES];
        else if (beforeFull.size.width >= 80 && beforeFull.size.height >= 80) [w setFrame:beforeFull display:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ fsBusy = NO; });
    };
    if (!isFull(w)) { back(YES); return; }
    fsBusy = YES;
    toggleFullScreen();
    whenFull(w, NO, 40, back);
}

static void installFullScreen(void) {
    int owner = [NSProcessInfo.processInfo.environment[@"CARTUCCIA_OWNER"] intValue];
    [[NSDistributedNotificationCenter defaultCenter] addObserverForName:@"com.senzanomenero.cartuccia.fullscreen" object:nil
        queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
        NSNumber *from = n.userInfo[@"owner"], *pid = n.userInfo[@"pid"], *display = n.userInfo[@"display"];
        if (![from isKindOfClass:[NSNumber class]] || owner == 0 || from.intValue != owner) return;
        if (![pid isKindOfClass:[NSNumber class]] || pid.intValue != getpid()) return;
        NSWindow *w = thorWindows().firstObject;
        if (!w) return;
        if ([display isKindOfClass:[NSNumber class]]) {
            for (NSScreen *s in NSScreen.screens) {
                NSNumber *id = s.deviceDescription[@"NSScreenNumber"];
                if ([id isKindOfClass:[NSNumber class]] && id.unsignedIntValue == display.unsignedIntValue) { enterFull(w, s); return; }
            }
            return;   // monitor scollegato nel frattempo
        }
        id raw = n.userInfo[@"frame"];
        exitFull(w, [raw isKindOfClass:[NSString class]] ? raw : nil);
    }];
}

static void watchPresentation(void) {
    NSNotificationCenter *c = [NSNotificationCenter defaultCenter];
    for (NSString *name in @[NSWindowWillEnterFullScreenNotification, NSWindowDidEnterFullScreenNotification, NSApplicationDidBecomeActiveNotification,
                             NSWindowDidBecomeKeyNotification]) {
        [c addObserverForName:name object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
            enforcePolicy();
            patchFullScreenOptions();
            dispatch_async(dispatch_get_main_queue(), ^{ fixPresentation(); restoreFrame(); preventActivation(); });
        }];
    }
}

__attribute__((constructor)) static void thorMenuInit(void) {
    target = [CTMenuTarget new];
    hideDock = [NSProcessInfo.processInfo.environment[@"CARTUCCIA_HIDE_DOCK"] isEqual:@"1"];
    installKeymap();
    installRaise();
    dispatch_async(dispatch_get_main_queue(), ^{ enforcePolicy(); watchPresentation(); followPrimary(); reportFrames(); installPlace(); installHandle(); installPower(); installFullScreen(); });
    // SDL crea la barra dei menu all'avvio: si riprova per qualche secondo (e se la ricrea, si rimette il menu)
    for (int n = 1; n <= 30; n++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(n * 0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            install();
            localizeMenus();
            restoreFrame();
            preventActivation();
            installDockMenu();
            enforcePolicy();
            patchFullScreenOptions();
            fixPresentation();
        });
    }
}
