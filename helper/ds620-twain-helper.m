// ds620-twain-helper: x86_64 TWAIN bridge for the Brother DS-620.
// Build: clang -arch x86_64 (see scripts/build-helper.sh). Run: arch -x86_64 ds620-twain-helper
//
// Protocol: JSON lines on stdin/stdout. Each request {"id":N,"cmd":"info|status|scan|calibrate|quit",...}
// gets exactly one reply {"id":N,"ok":true,...} or {"id":N,"ok":false,"error":{"code":"...","message":"..."}}.
// Error codes: noPaper timeout paperJam deviceNotFound offline unsupported badRequest failed.
// The TWAIN data source writes to stdout, so fd 1 is redirected to stderr and the protocol uses a private dup.
// A watchdog thread enforces a deadline on every command: on expiry it replies "timeout" and exits.
#import <Foundation/Foundation.h>
#import <CoreServices/CoreServices.h>
#include <dlfcn.h>
#import <objc/runtime.h>
#include <unistd.h>
#include <stdint.h>
#include <pthread.h>
#include <signal.h>
#include <math.h>

typedef uint16_t U16; typedef int16_t I16; typedef uint32_t U32; typedef int32_t I32; typedef uint8_t U8;
typedef struct { I16 Whole; U16 Frac; } FIX32;
typedef struct { U16 Major, Minor, Language, Country; char Info[34]; } TWVER;
typedef struct { void *Id; TWVER Version; U16 ProtoMajor, ProtoMinor; U32 Groups; char Manu[34], Family[34], Name[34]; } TWID;
typedef struct { U16 ShowUI, ModalUI; void *hParent; } TWUI;
typedef struct { U16 Cap, ConType; void *hContainer; } TWCAP;
typedef struct { U16 ItemType; U32 Item; } TWONE;
typedef struct { U16 ItemType; U32 NumItems, Cur, Def; U8 List[1]; } TWENUM;
typedef struct { U16 ItemType; U32 Min, Max, Step, Def, Cur; } TWRANGE;
typedef struct { U16 ItemType; U32 NumItems; U8 List[1]; } TWARRAY;
typedef struct { FIX32 X, Y; I32 W, L; I16 Spp; I16 Bps[8]; I16 Bpp; U16 Planar; I16 PixType; U16 Comp; } TWIMGINFO;
typedef struct { U16 Count; U32 EOJ; } TWPEND;
typedef struct { char File[256]; U16 Format; I16 VRef; } TWSETUPFILE;
typedef struct { U32 Min, Max, Pref; } TWSETUPMEM;
typedef struct { U32 Flags, Len; void *Mem; } TWMEM;
typedef struct { U16 Comp; U32 BPR, Cols, Rows, XOff, YOff, Written; TWMEM Mem; } TWMEMXFER;
typedef struct { void *pEvent; U16 Msg; } TWEVENT;
typedef struct { U16 CC, Res; } TWSTATUS;

enum { DG_CONTROL=1, DG_IMAGE=2 };
enum { DAT_CAP=1, DAT_EVENT=2, DAT_IDENTITY=3, DAT_PARENT=4, DAT_PEND=5, DAT_SETUPMEM=6, DAT_SETUPFILE=7, DAT_STATUS=8, DAT_UI=9,
       DAT_IMGINFO=0x101, DAT_IMGLAYOUT=0x102, DAT_IMGMEM=0x103, DAT_IMGNATIVE=0x104, DAT_IMGFILE=0x105 };
enum { MSG_GET=1, MSG_GETCUR=2, MSG_GETDEF=3, MSG_GETFIRST=4, MSG_GETNEXT=5, MSG_SET=6, MSG_RESET=7, MSG_QSUPPORT=8,
       MSG_XFERREADY=0x101, MSG_CLOSEDSREQ=0x102, MSG_CLOSEDSOK=0x103, MSG_OPENDSM=0x301, MSG_CLOSEDSM=0x302,
       MSG_OPENDS=0x401, MSG_CLOSEDS=0x402, MSG_DISABLEDS=0x501, MSG_ENABLEDS=0x502, MSG_PROCESSEVENT=0x601, MSG_ENDXFER=0x701 };
enum { RC_SUCCESS=0, RC_FAILURE=1, RC_CHECKSTATUS=2, RC_CANCEL=3, RC_DSEVENT=4, RC_NOTDSEVENT=5, RC_XFERDONE=6, RC_ENDOFLIST=7 };

typedef U16 (*DSMFn)(TWID *origin, TWID *dest, U32 dg, U16 dat, U16 msg, void *data);
static DSMFn dsm; static TWID app, ds; static int dsmOpen, dsOpen;

static const char *ccName(U16 c){ static const char*n[]={"SUCCESS","BUMMER","LOWMEMORY","NODS","MAXCONNECTIONS","OPERATIONERROR","BADCAP","?7","?8","BADPROTOCOL","BADVALUE","SEQERROR","BADDEST","CAPUNSUPPORTED","CAPBADOPERATION","CAPSEQERROR","DENIED","FILEEXISTS","FILENOTFOUND","NOTEMPTY","PAPERJAM","PAPERDOUBLEFEED","FILEWRITEERROR","CHECKDEVICEONLINE"}; return c<24?n[c]:"?"; }


// ---- TWAIN plumbing -------------------------------------------------------
static U16 lastCC;
static U16 call(TWID *dest, U32 dg, U16 dat, U16 msg, void *d){
  U16 rc = dsm(&app, dest, dg, dat, msg, d);
  lastCC = 0;
  if (rc != RC_SUCCESS && rc != RC_ENDOFLIST && rc != RC_XFERDONE && rc != RC_DSEVENT && rc != RC_NOTDSEVENT) {
    TWSTATUS st = {0}; dsm(&app, dest, DG_CONTROL, DAT_STATUS, MSG_GET, &st); lastCC = st.CC;
  }
  return rc;
}
#define DSC(dg,dat,msg,d) call(&ds,dg,dat,msg,d)
enum { CC_PAPERJAM=20, CC_DOUBLEFEED=21, CC_CHECKONLINE=23 };

static int itemSize(U16 t){ switch(t){case 0:case 3:return 1;case 1:case 4:return 2;case 2:case 5:case 6:case 7:return 4;case 8:return 16;case 9:return 34;case 0xa:return 66;case 0xb:return 130;case 0xc:return 256;} return 4; }

/// Reads a cap's current value as a ONEVALUE/ENUM/RANGE current item (raw 32-bit). Returns 1 on success.
static int getCapCur(U16 cap, U32 *out){
  TWCAP c = {cap, 0xFFFF, NULL};
  if (DSC(DG_CONTROL, DAT_CAP, MSG_GETCUR, &c) != RC_SUCCESS) return 0;
  int ok = 0;
  U8 *p = c.hContainer ? *(U8 **)c.hContainer : NULL;   // Mac Handle: pointer to master pointer
  if (p) {
    if (c.ConType == 5) { TWONE *o = (TWONE *)p; *out = o->Item; ok = 1; }
    else if (c.ConType == 4) { TWENUM *e = (TWENUM *)p; if (e->Cur < e->NumItems) { int sz = itemSize(e->ItemType); U32 v = 0; memcpy(&v, e->List + e->Cur * sz, sz < 4 ? sz : 4); *out = v; ok = 1; } }
    else if (c.ConType == 6) { TWRANGE *r = (TWRANGE *)p; *out = r->Cur; ok = 1; }
  }
  if (c.hContainer) DisposeHandle((Handle)c.hContainer);
  return ok;
}
static U16 setCapOne(U16 cap, U16 type, U32 val){
  Handle hh = NewHandle(sizeof(TWONE)); TWONE o = {type, val}; memcpy(*hh, &o, sizeof o);
  TWCAP c = {cap, 5, (void *)hh};
  U16 rc = DSC(DG_CONTROL, DAT_CAP, MSG_SET, &c);
  DisposeHandle(hh);
  return rc;
}
static U16 setCapFix(U16 cap, double v){
  FIX32 f; double fl = floor(v); f.Whole = (I16)fl; f.Frac = (U16)((v - fl) * 65536.0);
  U32 raw; memcpy(&raw, &f, 4); return setCapOne(cap, 7, raw);
}

static FIX32 fixOf(double v){ FIX32 f; double fl = floor(v); f.Whole = (I16)fl; f.Frac = (U16)((v - fl) * 65536.0); return f; }
// ICAP_FRAMES (0x1114): one TW_FRAME (left, top, right, bottom in inches) for custom and long pages.
static U16 setFrame(double l, double t, double r, double b){
  typedef struct { U16 ItemType; FIX32 L, T, R, B; } TWONEFRAME;
  Handle hh = NewHandle(sizeof(TWONEFRAME)); TWONEFRAME o = {8, fixOf(l), fixOf(t), fixOf(r), fixOf(b)}; memcpy(*hh, &o, sizeof o);
  TWCAP c = {0x1114, 5, (void *)hh};
  U16 rc = DSC(DG_CONTROL, DAT_CAP, MSG_SET, &c);
  DisposeHandle(hh);
  return rc;
}

// ---- protocol / watchdog --------------------------------------------------
static int protoFd = -1;
static pthread_mutex_t outLock = PTHREAD_MUTEX_INITIALIZER;
static volatile long curId = -1;          // id of command in flight (-1 = idle)
static volatile double deadlineAt = 0;    // CFAbsoluteTime; 0 = none

static void writeLine(NSDictionary *d){
  NSData *j = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
  if (!j) return;
  pthread_mutex_lock(&outLock);
  NSMutableData *m = [j mutableCopy]; [m appendBytes:"\n" length:1];
  const char *b = m.bytes; size_t n = m.length;
  while (n) { ssize_t w = write(protoFd, b, n); if (w <= 0) break; b += w; n -= w; }
  pthread_mutex_unlock(&outLock);
}
static NSDictionary *errReply(long id, NSString *code, NSString *msg){
  return @{@"id":@(id), @"ok":@NO, @"error":@{@"code":code, @"message":msg}};
}
static void setDeadline(double secs){ deadlineAt = CFAbsoluteTimeGetCurrent() + secs; }

static void *watchdog(void *arg){
  for (;;) {
    usleep(100000);
    double d = deadlineAt;
    if (curId >= 0 && d > 0 && CFAbsoluteTimeGetCurrent() > d) {
      writeLine(errReply(curId, @"timeout", @"The scanner did not respond in time."));
      _exit(3);
    }
  }
  return NULL;
}

// ---- session --------------------------------------------------------------
static void closeSession(void){
  if (dsOpen) { call(NULL, DG_CONTROL, DAT_IDENTITY, MSG_CLOSEDS, &ds); dsOpen = 0; }
  if (dsmOpen) { void *p = NULL; call(NULL, DG_CONTROL, DAT_PARENT, MSG_CLOSEDSM, &p); dsmOpen = 0; }
}
/// 0 ok, 1 DSM/driver failure, 2 scanner not found.
static int openSession(void){
  if (dsOpen) return 0;
  static void *h; static int loaded;
  if (!loaded) {
    h = dlopen("/System/Library/Frameworks/TWAIN.framework/TWAIN", RTLD_NOW);
    dsm = h ? dlsym(h, "DSM_Entry") : NULL; loaded = 1;
  }
  if (!dsm) return 1;
  if (!dsmOpen) {
    memset(&app, 0, sizeof app); app.Version.Major = 1; app.Version.Language = 2; app.Version.Country = 1;
    strcpy(app.Version.Info, "1.0"); app.ProtoMajor = 1; app.ProtoMinor = 9; app.Groups = DG_CONTROL | DG_IMAGE;
    strcpy(app.Manu, "ds620"); strcpy(app.Family, "ds620-scan"); strcpy(app.Name, "ds620-twain-helper");
    void *parent = NULL;
    if (call(NULL, DG_CONTROL, DAT_PARENT, MSG_OPENDSM, &parent) != RC_SUCCESS) return 1;
    dsmOpen = 1;
  }
  TWID cand; memset(&cand, 0, sizeof cand); int found = 0;
  U16 rc = call(NULL, DG_CONTROL, DAT_IDENTITY, MSG_GETFIRST, &cand);
  while (rc == RC_SUCCESS) {
    if (strstr(cand.Name, "DS-620") && !found) { ds = cand; found = 1; }
    rc = call(NULL, DG_CONTROL, DAT_IDENTITY, MSG_GETNEXT, &cand);
  }
  if (!found) { closeSession(); return 2; }
  if (call(NULL, DG_CONTROL, DAT_IDENTITY, MSG_OPENDS, &ds) != RC_SUCCESS) { closeSession(); return 2; }
  dsOpen = 1;
  return 0;
}
/// Opens the session or fills `reply` with an error. Returns YES on success.
/// The driver pops up its own progress windows from worker threads; AppKit traps that. Run every
/// argument-less void method of its dialog controller on the main queue instead (async: main may be blocked in a TWAIN call).
static void tameDriverDialogs(void){
  static BOOL done; if (done) return; done = YES;
  // ENDXFER asks "scan more pages?" in a window nobody can answer here; skip the question.
  Class ds = NSClassFromString(@"DS620DS"); Method tb = ds ? class_getInstanceMethod(ds, NSSelectorFromString(@"toBeContinued")) : NULL;
  if (tb) method_setImplementation(tb, imp_implementationWithBlock(^BOOL(id me) { return NO; }));
  Class c = NSClassFromString(@"DialogBoxController"); if (!c) return;
  unsigned n = 0; Method *ms = class_copyMethodList(c, &n);
  for (unsigned i = 0; i < n; i++) {
    const char *enc = method_getTypeEncoding(ms[i]);
    if (!enc || strncmp(enc, "v16@0:8", 7) != 0) continue;
    SEL sel = method_getName(ms[i]);
    NSString *name = NSStringFromSelector(sel);   // memory management and teardown must stay synchronous
    if ([@[@"dealloc", @"release", @"retain", @"autorelease", @".cxx_destruct"] containsObject:name]) continue;
    IMP orig = method_getImplementation(ms[i]);
    method_setImplementation(ms[i], imp_implementationWithBlock(^(id me) {
      if ([NSThread isMainThread]) ((void(*)(id, SEL))orig)(me, sel);
      else dispatch_async(dispatch_get_main_queue(), ^{ ((void(*)(id, SEL))orig)(me, sel); });
    }));
  }
  free(ms);
}

static BOOL ensure(long id, NSDictionary **reply){
  int r = openSession();
  if (r == 0) { tameDriverDialogs(); return YES; }
  *reply = r == 2 ? errReply(id, @"deviceNotFound", @"Brother DS-620 not found.")
                  : errReply(id, @"failed", @"TWAIN driver could not be opened.");
  return NO;
}

// ---- commands -------------------------------------------------------------
/// Mac TWAIN strings are Pascal strings (length byte first); fall back to C strings if the first byte is printable.
static NSString *str(const char *s, int maxLen){
  unsigned n = (U8)s[0];
  if (n < 32 && n < (unsigned)maxLen) return [[NSString alloc] initWithBytes:s + 1 length:n encoding:NSUTF8StringEncoding] ?: @"";
  return [NSString stringWithUTF8String:s] ?: @"";
}

static NSDictionary *cmdInfo(long id){
  NSDictionary *e; if (!ensure(id, &e)) return e;
  NSMutableDictionary *r = [@{@"id":@(id), @"ok":@YES,
    @"model":str(ds.Name, 34), @"manufacturer":str(ds.Manu, 34), @"family":str(ds.Family, 34),
    @"version":[NSString stringWithFormat:@"%u.%u", ds.Version.Major, ds.Version.Minor],
    @"versionInfo":str(ds.Version.Info, 34), @"protocol":[NSString stringWithFormat:@"%u.%u", ds.ProtoMajor, ds.ProtoMinor]} mutableCopy];
  // CAP_SERIALNUMBER (0x1024) is a string cap; read it by hand.
  TWCAP c = {0x1024, 0xFFFF, NULL};
  if (DSC(DG_CONTROL, DAT_CAP, MSG_GET, &c) == RC_SUCCESS && c.hContainer) {
    U8 *p = *(U8 **)c.hContainer;
    if (p && c.ConType == 5) { TWONE *o = (TWONE *)p; if (o->ItemType >= 9) r[@"serial"] = str((const char *)&o->Item, 32); }
    DisposeHandle((Handle)c.hContainer);
  }
  return r;
}

static NSDictionary *cmdStatus(long id){
  if (openSession() != 0) return @{@"id":@(id), @"ok":@YES, @"online":@NO, @"feederLoaded":@NO};
  U32 v = 1; BOOL online = YES, loaded = NO;
  if (getCapCur(0x100f, &v)) online = (v & 0xFFFF) != 0;
  if (getCapCur(0x1003, &v)) loaded = (v & 0xFFFF) != 0;
  else if (!online) closeSession();
  return @{@"id":@(id), @"ok":@YES, @"online":@(online), @"feederLoaded":@(loaded)};
}

static int twssFor(NSString *s){
  if ([s isEqualToString:@"a4"]) return 1; if ([s isEqualToString:@"letter"]) return 3; if ([s isEqualToString:@"legal"]) return 4;
  if ([s isEqualToString:@"a5"]) return 5; if ([s isEqualToString:@"a6"]) return 13;
  if ([s isEqualToString:@"b5"]) return 2; if ([s isEqualToString:@"card"]) return 30; return -1;
}

static NSDictionary *twainFailure(long id, const char *what){
  if (lastCC == CC_PAPERJAM || lastCC == CC_DOUBLEFEED) return errReply(id, @"paperJam", @"Paper jam or double feed.");
  if (lastCC == CC_CHECKONLINE) return errReply(id, @"offline", @"The scanner is offline.");
  return errReply(id, @"failed", [NSString stringWithFormat:@"%s failed (cc=%s).", what, ccName(lastCC)]);
}


static NSDictionary *cmdScan(long id, NSDictionary *q){
  NSDictionary *e; if (!ensure(id, &e)) return e;
  int dpi = [q[@"dpi"] intValue]; if (dpi < 72) dpi = 72; if (dpi > 600) dpi = 600;
  int pix = [q[@"pixelType"] intValue]; if (pix < 0 || pix > 2) pix = 2;
  double timeout = [q[@"timeoutSec"] doubleValue]; if (timeout < 5) timeout = 5; if (timeout > 300) timeout = 300;
  NSString *outDir = q[@"outDir"];
  if (![outDir isKindOfClass:[NSString class]] || !outDir.length) return errReply(id, @"badRequest", @"outDir required.");
  [[NSFileManager defaultManager] createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:nil];

  U32 loaded = 0;
  if (getCapCur(0x1003, &loaded) && (loaded & 0xFFFF) == 0) return errReply(id, @"noPaper", @"No paper in the feeder.");

  setCapOne(0x1002, 6, 1);                 // CAP_FEEDERENABLED
  setCapOne(0x0001, 1, 1);                 // CAP_XFERCOUNT = 1: with -1 the driver's ENDXFER opens a "scan more?" window that blocks/crashes a headless helper
  setCapOne(0x0103, 4, 1);                 // ICAP_XFERMECH = file
  setCapOne(0x0101, 4, pix);               // ICAP_PIXELTYPE
  setCapFix(0x1118, dpi); setCapFix(0x1119, dpi);
  if (q[@"brightness"]) setCapFix(0x1101, MAX(-999, MIN(1000, [q[@"brightness"] doubleValue])));
  if (q[@"contrast"]) setCapFix(0x1103, MAX(-999, MIN(1000, [q[@"contrast"] doubleValue])));
  if ([q[@"pageSize"] isKindOfClass:[NSString class]]) { int s = twssFor(q[@"pageSize"]); if (s >= 0) setCapOne(0x1122, 4, s); }

  // Custom size / long page: explicit frame in inches (max 8.5 x 32).
  if ([q[@"frame"] isKindOfClass:[NSArray class]] && [q[@"frame"] count] == 4) {
    NSArray *f = q[@"frame"];
    double w = MAX(0.5, MIN(8.5, [f[2] doubleValue])), h = MAX(0.5, MIN(32, [f[3] doubleValue]));
    setFrame([f[0] doubleValue], [f[1] doubleValue], w, h);
  }

  TWUI ui = {0, 0, NULL};
  U16 rc = DSC(DG_CONTROL, DAT_UI, MSG_ENABLEDS, &ui);
  if (rc != RC_SUCCESS && rc != RC_CHECKSTATUS) { NSDictionary *f = twainFailure(id, "ENABLEDS"); closeSession(); return f; }

  NSMutableArray *files = [NSMutableArray array];
  NSDictionary *fail = nil;
  double end = CFAbsoluteTimeGetCurrent() + timeout; BOOL ready = NO;
  setDeadline(timeout + 15);
  while (CFAbsoluteTimeGetCurrent() < end && !ready) {
    @autoreleasepool { [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]]; }
    TWEVENT ev = {NULL, 0}; DSC(DG_CONTROL, DAT_EVENT, MSG_PROCESSEVENT, &ev);
    if (ev.Msg == MSG_CLOSEDSREQ) { fail = errReply(id, @"failed", @"Scanner closed the session."); break; }
    // The Brother driver never posts XFERREADY with the UI off; a successful IMGINFO means a page is waiting.
    TWIMGINFO pi; memset(&pi, 0, sizeof pi);
    ready = ev.Msg == MSG_XFERREADY || DSC(DG_IMAGE, DAT_IMGINFO, MSG_GET, &pi) == RC_SUCCESS;
  }
  if (!ready && !fail) {
    // Feeder may have been emptied while we waited.
    U32 l = 1; BOOL empty = getCapCur(0x1003, &l) && (l & 0xFFFF) == 0;
    fail = empty ? errReply(id, @"noPaper", @"No paper in the feeder.") : errReply(id, @"timeout", @"No page arrived before the timeout.");
  }
  static int seq = 0;
  while (ready && !fail) {
    setDeadline(90);                                      // per page
    TWIMGINFO ii; memset(&ii, 0, sizeof ii); DSC(DG_IMAGE, DAT_IMGINFO, MSG_GET, &ii);
    TWSETUPFILE sf; memset(&sf, 0, sizeof sf);
    NSString *path = [outDir stringByAppendingPathComponent:[NSString stringWithFormat:@"s%d.tiff", seq++]];
    if (path.length >= sizeof sf.File) { fail = errReply(id, @"badRequest", @"outDir path too long."); break; }
    strcpy(sf.File, path.UTF8String); sf.Format = 1;     // TWFF_TIFF
    if (DSC(DG_CONTROL, DAT_SETUPFILE, MSG_SET, &sf) != RC_SUCCESS) { fail = twainFailure(id, "SETUPFILEXFER"); break; }
    rc = DSC(DG_IMAGE, DAT_IMGFILE, MSG_GET, NULL);
    if (rc != RC_XFERDONE && rc != RC_SUCCESS) { fail = twainFailure(id, "IMAGEFILEXFER"); break; }
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) { fail = errReply(id, @"failed", [NSString stringWithFormat:@"Driver reported success but wrote no file at %@.", path]); break; }
    [files addObject:path];
    TWPEND pend = {0};
    rc = DSC(DG_CONTROL, DAT_PEND, MSG_ENDXFER, &pend);
    if (rc != RC_SUCCESS) { fail = twainFailure(id, "ENDXFER"); break; }
    if (pend.Count == 0) break;                           // all pages done
    // Count is -1 ("more may come") with XFERCOUNT=-1; the driver then blocks waiting for a page that never arrives.
    // Stop as soon as the feeder is empty.
    { U32 l = 1; if (getCapCur(0x1003, &l) && (l & 0xFFFF) == 0) break; }
  }
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];   // let queued driver-dialog work run
  { TWPEND pend = {0}; DSC(DG_CONTROL, DAT_PEND, MSG_RESET, &pend); }
  DSC(DG_CONTROL, DAT_UI, MSG_DISABLEDS, &ui);
  if (fail) {
    NSString *code = fail[@"error"][@"code"];
    if (files.count == 0) {
      if (![code isEqualToString:@"noPaper"] && ![code isEqualToString:@"timeout"]) closeSession();
      return fail;
    }
    // Partial success: hand back what we have so no scanned page is lost.
    closeSession();
    return @{@"id":@(id), @"ok":@YES, @"files":files, @"partial":fail[@"error"]};
  }
  return @{@"id":@(id), @"ok":@YES, @"files":files};
}

static NSDictionary *dispatch(NSDictionary *q){
  long id = [q[@"id"] longValue]; NSString *cmd = q[@"cmd"];
  if ([cmd isEqualToString:@"info"]) return cmdInfo(id);
  if ([cmd isEqualToString:@"status"]) return cmdStatus(id);
  if ([cmd isEqualToString:@"scan"]) return cmdScan(id, q);
  if ([cmd isEqualToString:@"calibrate"]) return errReply(id, @"unsupported", @"Calibration is not available through TWAIN.");
  return errReply(id, @"badRequest", [NSString stringWithFormat:@"Unknown command %@.", cmd]);
}

int main(int argc, char **argv){
  protoFd = dup(1); dup2(2, 1);                // keep the protocol channel away from driver chatter
  signal(SIGPIPE, SIG_IGN);
  pthread_t t; pthread_create(&t, NULL, watchdog, NULL);
  @autoreleasepool {
    char *line = NULL; size_t cap = 0;
    while (getline(&line, &cap, stdin) > 0) {
      @autoreleasepool {
        NSData *d = [NSData dataWithBytes:line length:strlen(line)];
        id q = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
        if (![q isKindOfClass:[NSDictionary class]]) { writeLine(errReply(0, @"badRequest", @"Invalid JSON.")); continue; }
        if ([q[@"cmd"] isEqualToString:@"quit"]) break;
        curId = [q[@"id"] longValue]; setDeadline(25);
        NSDictionary *r = dispatch(q);
        curId = -1; deadlineAt = 0;
        writeLine(r);
      }
    }
    closeSession();
  }
  return 0;
}
