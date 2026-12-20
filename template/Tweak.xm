#import "Menu.h"
#import "r16menu/Headers/MemoryPatch.hpp"
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <vector>
#include <string>
#include <map>
#include <cmath>
#include <cstdint>
#include <cstdlib>

// Target image
static const char *kPatchImage = "YWP";

static std::map<std::string, std::vector<MemoryPatch>> gDynamicPatches;
static std::map<std::string, std::string> gDynamicState;
static dispatch_source_t gPollTimer = nil;

static const uint64_t O_HP=0xF1680;
static const uint64_t O_SPEED_CAVE=0x3F50;
static const uint64_t O_SPEED_JUMP=0x64ED74;
static const uint64_t O_PUZ_CAVE=0x3F00;
static const uint64_t O_PUZ_JUMP=0x1FCEEC;
static const uint64_t O_NO_DROP=0x85867C;
static const uint64_t O_SKILL=0xA6D280;
static const uint64_t O_DMG_JUMP=0xF1648;
static const uint64_t O_DMG_CAVE=0x3F20;
static const uint64_t O_INVINCIBLE=0x14BCA04;
static const uint64_t O_RESULT_SKIP=0x14AE648;
static const uint64_t O_LEVEL_SKIP=0x8A5F0;
static const uint64_t O_CLEAR_SEC=0x33FAA0;
static const uint64_t O_CLEAR_LONG1=0x33FAE0;
static const uint64_t O_CLEAR_LONG2=0x33FB20;
static const uint64_t O_CLEAR_EXTRA1=0x33FB60;
static const uint64_t O_CLEAR_EXTRA2=0x33FBA0;
static const uint64_t O_CLEAR_EXTRA3=0x33FDA4;
static const uint64_t O_BIG1=0x1F8FD8;
static const uint64_t O_BIG2=0x1F9664;
static const uint64_t O_TYPE1=0x1F8FE4;
static const uint64_t O_TYPE2=0x1F9668;
static const uint64_t O_STRAIGHT=0x1162F90;
static const uint64_t O_FEVER=0x10789FC;
static const uint64_t O_BONUS=0x17C7968;

static NSString *LEHex(uint32_t word) {
    return [NSString stringWithFormat:@"%02X%02X%02X%02X",
        (unsigned)(word&255),
        (unsigned)((word>>8)&255),
        (unsigned)((word>>16)&255),
        (unsigned)((word>>24)&255)];
}

static void RestoreDynamic(const std::string &key) {
    auto it=gDynamicPatches.find(key);
    if(it==gDynamicPatches.end()) return;

    for(auto p=it->second.rbegin(); p!=it->second.rend(); ++p)
        p->Restore();

    gDynamicPatches.erase(it);
    gDynamicState.erase(key);
}

static void ApplyDynamic(
    const std::string &key,
    const std::vector<std::pair<uint64_t,NSString *>> &items,
    NSString *state
) {
    auto old=gDynamicState.find(key);
    std::string newState=[state UTF8String] ?: "";

    if(old!=gDynamicState.end() && old->second==newState)
        return;

    RestoreDynamic(key);

    std::vector<MemoryPatch> applied;

    for(const auto &item:items) {
        MemoryPatch patch=MemoryPatch::createWithHex(
            kPatchImage,
            item.first,
            [item.second UTF8String]
        );

        if(patch.isValid() && patch.Modify())
            applied.push_back(patch);
    }

    gDynamicPatches[key]=applied;
    gDynamicState[key]=newState;
}

static uint32_t FloatWord(float value) {
    union {
        float f;
        uint32_t u;
    } v;

    v.f=value;
    return v.u;
}

// Speed
static std::vector<std::pair<uint64_t,NSString *>> SpeedPatches(int n) {
    static const uint32_t imm[6]={
        0,0x70,0x00,0x08,0x10,0x14
    };

    uint32_t mov=(0x1E601000u | (imm[n]<<13) | 2u);

    return {
        {O_SPEED_CAVE+0x00,@"0008611E"},
        {O_SPEED_CAVE+0x04,LEHex(mov)},
        {O_SPEED_CAVE+0x08,@"0008621E"},
        {O_SPEED_CAVE+0x0C,@"872B1914"},
        {O_SPEED_JUMP,@"77D4E617"}
    };
}

// Delay
static int NearestDelay(int n) {
    const int steps[]={5,10,20,30,40,50,55};

    int best=steps[0];
    int distance=abs(n-best);

    for(int v:steps) {
        if(abs(n-v)<distance) {
            best=v;
            distance=abs(n-v);
        }
    }

    return best;
}

static std::vector<std::pair<uint64_t,NSString *>> DelayPatches(int n) {
    uint32_t u=FloatWord(1.0f/(float)n);

    uint32_t movz=(0x52800009u|((u&0xFFFFu)<<5));
    uint32_t movk=(0x72A00009u|((u>>16)<<5));

    return {
        {O_PUZ_CAVE+0x00,LEHex(movz)},
        {O_PUZ_CAVE+0x04,LEHex(movk)},
        {O_PUZ_CAVE+0x08,@"3001271E"},
        {O_PUZ_CAVE+0x0C,@"0808301E"},
        {O_PUZ_CAVE+0x10,@"F8E30714"},
        {O_PUZ_JUMP,@"051CF817"}
    };
}

// Damage
static const uint32_t kDamageValues[18]={
    0,
    13486,23417,31284,41892,52341,
    61203,72845,81934,91247,134862,
    112384,123847,10384726,20394817,
    30192847,50938472,90384726
};

static std::vector<std::pair<uint64_t,NSString *>> DamagePatches(int n) {
    uint32_t v=kDamageValues[n];

    uint32_t movz=(0x52800013u|((v&0xFFFFu)<<5));
    uint32_t movk=(0x72A00013u|(((v>>16)&0xFFFFu)<<5));

    return {
        {O_DMG_CAVE+0x00,LEHex(movz)},
        {O_DMG_CAVE+0x04,LEHex(movk)},
        {O_DMG_CAVE+0x08,@"C9B50314"},
        {O_DMG_JUMP,@"364AFC17"}
    };
}

static int ClampInt(int v,int lo,int hi) {
    return v<lo?lo:(v>hi?hi:v);
}

// Dynamic controls
static void PollDynamicControls(void) {

    int speed=ClampInt(
        (int)roundf([menu getFloat:@"倍速"]),1,5
    );

    if([menu getSwitchOnForSwitch:@"倍速"])
        ApplyDynamic(
            "speed",
            SpeedPatches(speed),
            [NSString stringWithFormat:@"%d",speed]
        );
    else
        RestoreDynamic("speed");


    int delay=NearestDelay(
        (int)roundf([menu getFloat:@"遅延"])
    );

    if([menu getSwitchOnForSwitch:@"遅延"])
        ApplyDynamic(
            "delay",
            DelayPatches(delay),
            [NSString stringWithFormat:@"%d",delay]
        );
    else
        RestoreDynamic("delay");


    int damage=ClampInt(
        (int)roundf([menu getFloat:@"ダメージ"]),1,17
    );

    if([menu getSwitchOnForSwitch:@"ダメージ"])
        ApplyDynamic(
            "damage",
            DamagePatches(damage),
            [NSString stringWithFormat:@"%d",damage]
        );
    else
        RestoreDynamic("damage");


    if([menu getSwitchOnForSwitch:@"全部同じぷに"]) {
        int idx=ClampInt(
            [menu getIndexForString:@"ぷに種類"],0,4
        );

        const int typeMap[5]={3,1,0,2,4};

        uint32_t word=
            0xD2800000u |
            (((uint32_t)typeMap[idx]&0xFFFFu)<<5) |
            27u;

        NSString *hex=LEHex(word);

        ApplyDynamic(
            "sameType",
            {{O_TYPE1,hex},{O_TYPE2,hex}},
            [NSString stringWithFormat:@"%d",idx]
        );
    }
    else {
        RestoreDynamic("sameType");
    }
}

// Menu setup
static void setUp(void) {

    [menu addSlider:@"倍速"
        description:@"1x - 5x"
        initialValue:2
        minValue:1
        maxValue:5];

    [menu addSlider:@"遅延"
        description:@"5 / 10 / 20 / 30 / 40 / 50 / 55"
        initialValue:20
        minValue:5
        maxValue:55];

    [menu addSlider:@"ダメージ"
        description:@"1 - 17 (段階選択)"
        initialValue:14
        minValue:1
        maxValue:17];


    [menu addPatch:@"ワンパン"
        description:@""
        offsets:@[[NSString stringWithFormat:@"0x%llX",O_HP]]
        hexPatches:@[@"49010A4B"]];

    [menu addPatch:@"無敵"
        description:@""
        offsets:@[[NSString stringWithFormat:@"0x%llX",O_INVINCIBLE]]
        hexPatches:@[@"E0031FAA"]];

    [menu addPatch:@"即技"
        description:@""
        offsets:@[[NSString stringWithFormat:@"0x%llX",O_SKILL]]
        hexPatches:@[@"E103261E"]];

    [menu addPatch:@"即フィーバー"
        description:@""
        offsets:@[[NSString stringWithFormat:@"0x%llX",O_FEVER]]
        hexPatches:@[@"E8031F2A"]];

    [menu addPatch:@"ボーナス玉"
        description:@""
        offsets:@[[NSString stringWithFormat:@"0x%llX",O_BONUS]]
        hexPatches:@[@"3F00086B"]];


    [menu addSwitch:@"全部同じぷに"
        description:@"選択した種類に統一"];

    [menu addIndexSwitch:@"ぷに種類"
        description:@"1～5"
        items:@[@"1",@"2",@"3",@"4",@"5"]];


    [menu addPatch:@"でかぷに"
        description:@""
        offsets:@[
            [NSString stringWithFormat:@"0x%llX",O_BIG1],
            [NSString stringWithFormat:@"0x%llX",O_BIG2]
        ]
        hexPatches:@[@"790080D2",@"7A0080D2"]];

    [menu addPatch:@"妖怪ドロップ無効"
        description:@""
        offsets:@[[NSString stringWithFormat:@"0x%llX",O_NO_DROP]]
        hexPatches:@[@"00008052"]];


    [menu addPatch:@"ステージ直線"
        description:@""
        offsets:@[[NSString stringWithFormat:@"0x%llX",O_STRAIGHT]]
        hexPatches:@[@"E203271E"]];

    [menu addPatch:@"リザルトスキップ"
        description:@""
        offsets:@[[NSString stringWithFormat:@"0x%llX",O_RESULT_SKIP]]
        hexPatches:@[@"1F040071"]];

    [menu addPatch:@"レベルアップ画面スキップ"
        description:@""
        offsets:@[[NSString stringWithFormat:@"0x%llX",O_LEVEL_SKIP]]
        hexPatches:@[@"C7050014"]];


    NSArray *clearOffsets=@[
        [NSString stringWithFormat:@"0x%llX",O_CLEAR_SEC],
        [NSString stringWithFormat:@"0x%llX",O_CLEAR_LONG1],
        [NSString stringWithFormat:@"0x%llX",O_CLEAR_LONG2],
        [NSString stringWithFormat:@"0x%llX",O_CLEAR_EXTRA1],
        [NSString stringWithFormat:@"0x%llX",O_CLEAR_EXTRA2],
        [NSString stringWithFormat:@"0x%llX",O_CLEAR_EXTRA3]
    ];

    [menu addPatch:@"クリアタイム約10秒"
        description:@""
        offsets:clearOffsets
        hexPatches:@[
            @"420180D2",
            @"420180D2",
            @"420180D2",
            @"420180D2",
            @"420180D2",
            @"420180D2"
        ]];


    // Poll dynamic controls
    if(!gPollTimer) {
        gPollTimer=dispatch_source_create(
            DISPATCH_SOURCE_TYPE_TIMER,
            0,
            0,
            dispatch_get_main_queue()
        );

        dispatch_source_set_timer(
            gPollTimer,
            dispatch_time(DISPATCH_TIME_NOW,0),
            (uint64_t)(0.25*NSEC_PER_SEC),
            (uint64_t)(0.03*NSEC_PER_SEC)
        );

        dispatch_source_set_event_handler(
            gPollTimer,
            ^{
                PollDynamicControls();
            }
        );

        dispatch_resume(gPollTimer);
    }
}

// Start menu
static void startAuthentication(void) {

    r16Theme.baseColor=
        [UIColor colorWithRed:0.05 green:0.52 blue:1.0 alpha:0.95];

    [menu closeTaps:1
        width:270
        maxVisableToggles:6
        title:@"ぷにぷに Mod Menu"
        credits:@"PuniPuni Mod"];

    setUp();
}

static void didFinishLaunching(
    CFNotificationCenterRef center,
    void *observer,
    CFStringRef name,
    const void *object,
    CFDictionaryRef info
) {
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.8*NSEC_PER_SEC)),
        dispatch_get_main_queue(),
        ^{
            startAuthentication();
        }
    );
}

__attribute__((constructor))
static void initialize(void) {

    CFNotificationCenterAddObserver(
        CFNotificationCenterGetLocalCenter(),
        NULL,
        &didFinishLaunching,
        (CFStringRef)UIApplicationDidFinishLaunchingNotification,
        NULL,
        CFNotificationSuspensionBehaviorDrop
    );
}
