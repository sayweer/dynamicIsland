// Sistem genelindeki "şu an çalan" bilgisini satır satır JSON olarak dışarı verir.
//
// macOS 15.4'ten beri mediaremoted, Apple imzalı olmayan süreçlere boş yanıt veriyor.
// Bu kitaplık bu yüzden uygulamanın içine değil, sistemin kendi `/usr/bin/perl`'ine
// yüklenir ve uygulamayla borular üzerinden konuşur. macOS 27.2.1'de ölçüldü: aynı kod
// kendi ikilimizden 0 alan, perl içinden 11 alan döndürüyor.
//
// stdout (her satır bir JSON nesnesi):
//   {"type":"track","title":…,"artist":…,"album":…,"duration":…,"elapsed":…,"rate":…,
//    "timestamp":…,"playing":…,"bundle":…,"parent":…,"app":…,"artwork":"<kimlik>"}
//   {"type":"artwork","id":"<kimlik>","data":"<base64>"}   yalnız kapak değiştiğinde
//   {"type":"idle"}                                        çalan bir şey yok
// stdin: toggle | next | previous | seek <saniye>          boru kapanınca süreç biter
//
// Yoklama yoktur; satırlar yalnızca sistem bildirimi geldiğinde yazılır.

#import "NowPlayingBridge.h"
#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <signal.h>

typedef void (*RegisterFn)(dispatch_queue_t);
typedef void (*InfoFn)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*PlayingFn)(dispatch_queue_t, void (^)(Boolean));
typedef void (*ClientFn)(dispatch_queue_t, void (^)(id));
typedef Boolean (*CommandFn)(int, id);
typedef void (*SeekFn)(double);

static const int kCommandToggle = 2, kCommandNext = 4, kCommandPrevious = 5;

static InfoFn getInfo;
static PlayingFn getPlaying;
static ClientFn getClient;
static CommandFn sendCommand;
static SeekFn seekTo;
static NSString *lastArtwork;
static NSString *lastLine;
static BOOL refreshQueued;

static void emit(NSDictionary *object) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingSortedKeys error:NULL];
    if (!json) return;
    NSMutableData *line = [json mutableCopy];
    [line appendBytes:"\n" length:1];
    const char *bytes = line.bytes;
    size_t left = line.length;
    while (left > 0) {
        ssize_t written = write(STDOUT_FILENO, bytes, left);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) exit(0);  // Uygulama gitti; yetim kalma.
        bytes += written;
        left -= (size_t)written;
    }
}

static id field(NSDictionary *info, NSString *name) {
    return info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:name]];
}

static NSString *text(id value) {
    return [value isKindOfClass:NSString.class] ? value : @"";
}

static NSNumber *number(id value) {
    // JSON sonsuz/NaN taşıyamaz; canlı yayınlar süre olarak bunları bildirebiliyor.
    return [value isKindOfClass:NSNumber.class] && isfinite([value doubleValue]) ? value : @0;
}

static NSString *clientText(id client, NSString *key) {
    @try { return text([client valueForKey:key]); } @catch (NSException *e) { return @""; }
}

static NSString *digest(NSData *data) {
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < 12; i++) [hex appendFormat:@"%02x", hash[i]];
    return hex;
}

static void publish(NSDictionary *info, id client, BOOL playing) {
    NSString *title = text(field(info, @"Title"));
    if (title.length == 0) {
        if (![lastLine isEqualToString:@"idle"]) emit(@{@"type": @"idle"});
        lastLine = @"idle";
        return;
    }
    NSData *artwork = field(info, @"ArtworkData");
    NSString *artworkID = [artwork isKindOfClass:NSData.class] && artwork.length > 0 ? digest(artwork) : @"";
    if (artworkID.length > 0 && ![artworkID isEqualToString:lastArtwork]) {
        emit(@{@"type": @"artwork", @"id": artworkID, @"data": [artwork base64EncodedStringWithOptions:0]});
        lastArtwork = artworkID;
    }
    NSDate *stamp = field(info, @"Timestamp");
    NSDictionary *track = @{
        @"type": @"track",
        @"title": title,
        @"artist": text(field(info, @"Artist")),
        @"album": text(field(info, @"Album")),
        @"duration": number(field(info, @"Duration")),
        @"elapsed": number(field(info, @"ElapsedTime")),
        @"rate": number(field(info, @"PlaybackRate")),
        @"timestamp": @([stamp isKindOfClass:NSDate.class] ? stamp.timeIntervalSince1970 : 0),
        @"playing": @(playing),
        @"bundle": clientText(client, @"bundleIdentifier"),
        @"parent": clientText(client, @"parentApplicationBundleIdentifier"),
        @"app": clientText(client, @"displayName"),
        @"artwork": artworkID,
    };
    // Sistem aynı durumu art arda bildirebiliyor; değişmeyen satır tekrar yazılmaz.
    NSString *line = track.description;
    if ([line isEqualToString:lastLine]) return;
    lastLine = line;
    emit(track);
}

static void refresh(void) {
    dispatch_queue_t queue = dispatch_get_main_queue();
    getInfo(queue, ^(CFDictionaryRef raw) {
        NSDictionary *info = [(__bridge NSDictionary *)raw copy] ?: @{};
        getClient(queue, ^(id client) {
            getPlaying(queue, ^(Boolean playing) { publish(info, client, playing); });
        });
    });
}

/// Parça değişiminde birkaç bildirim peş peşe gelir; tek okumada birleştir.
static void queueRefresh(void) {
    if (refreshQueued) return;
    refreshQueued = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        refreshQueued = NO;
        refresh();
    });
}

static void handle(NSString *line) {
    if ([line isEqualToString:@"toggle"]) sendCommand(kCommandToggle, nil);
    else if ([line isEqualToString:@"next"]) sendCommand(kCommandNext, nil);
    else if ([line isEqualToString:@"previous"]) sendCommand(kCommandPrevious, nil);
    else if ([line hasPrefix:@"seek "]) seekTo(MAX([line substringFromIndex:5].doubleValue, 0));
}

static void listenForCommands(void) {
    static dispatch_source_t source;
    static NSMutableData *buffer;
    buffer = [NSMutableData data];
    source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(source, ^{
        char chunk[512];
        ssize_t count = read(STDIN_FILENO, chunk, sizeof chunk);
        if (count <= 0) exit(0);  // Uygulama kapandı ya da çöktü.
        [buffer appendBytes:chunk length:(NSUInteger)count];
        NSData *newline = [NSData dataWithBytes:"\n" length:1];
        NSRange end;
        while ((end = [buffer rangeOfData:newline options:0 range:NSMakeRange(0, buffer.length)]).location != NSNotFound) {
            NSData *line = [buffer subdataWithRange:NSMakeRange(0, end.location)];
            [buffer replaceBytesInRange:NSMakeRange(0, end.location + 1) withBytes:NULL length:0];
            handle([[NSString alloc] initWithData:line encoding:NSUTF8StringEncoding] ?: @"");
        }
    });
    dispatch_resume(source);
}

void nowplaying_bridge_main(void) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        void *remote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        RegisterFn registerFor = (RegisterFn)dlsym(remote, "MRMediaRemoteRegisterForNowPlayingNotifications");
        getInfo = (InfoFn)dlsym(remote, "MRMediaRemoteGetNowPlayingInfo");
        getPlaying = (PlayingFn)dlsym(remote, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
        getClient = (ClientFn)dlsym(remote, "MRMediaRemoteGetNowPlayingClient");
        sendCommand = (CommandFn)dlsym(remote, "MRMediaRemoteSendCommand");
        seekTo = (SeekFn)dlsym(remote, "MRMediaRemoteSetElapsedTime");
        if (!registerFor || !getInfo || !getPlaying || !getClient || !sendCommand || !seekTo) {
            exit(70);  // Gelecek bir macOS işlevi kaldırırsa uygulama yedek yola geçer.
        }
        registerFor(dispatch_get_main_queue());
        for (NSString *name in @[
                 @"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                 @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                 @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
             ]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil
                                                        usingBlock:^(NSNotification *note) { queueRefresh(); }];
        }
        listenForCommands();
        refresh();
    }
    CFRunLoopRun();
}
