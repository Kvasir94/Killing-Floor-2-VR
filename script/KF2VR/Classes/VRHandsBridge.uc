// Local prototype adapter. Stock weapons retain their inventory, firing,
// reload, animation notifies and FX. The native adapter supplies world poses.
class VRHandsBridge extends Actor config(Game) dependson(VRCompoundBowAuthority, VRMeleeTraits);

// Written only by the opt-in automated performance fixture; zero in play.
var transient int NativeBenchmarkPhase;
// Replay fault injection (#43): the network magazine channel ignores this many
// authority replies. Only the scripted-replay runner sets it; zero in play.
var transient int TestDropMagazineReplies;
// Root-owned counters survive presenter replacement and switching weapons.
var private int PhysicalSwingSerial[2];
var private int ReloadPropSerial;

struct VRHandState
{
    var vector Position;
    var rotator AimRotation;
    var KFWeapon Item;
    var int SupportOwner;
    var bool bGrip;
    var bool bGripArmed;
    var bool bTrigger;
    var bool bTriggerArmed;
    var vector FirePosition;
    var rotator FireRotation;
};

// Shared hand rig and placement code; each compatible gun supplies its own
// authored grip pose and moving support part. Array order is the Y cycle.
struct VRWeaponProfile
{
    var name WeaponClassName;
    var name RootBone;
    var name IdleAnimation;
    var name SupportBone;
    var name MuzzleSocket;
    var name SecondaryMuzzleSocket;
    var name LaserSocket;
    // Authored bore frame relative to RootBone (+X for ordinary rigs).
    // MG3 models its barrel along root +Z; aim and recoil remain bore-relative.
    var rotator BoreRotation;
    // Set when the muzzle socket hangs off a part that moves against the
    // receiver. The socket still gives the beam its origin; its rotation is
    // discarded in favour of the aim the shot itself uses.
    var bool bLaserUsesBoreRotation;
    var bool bFirearm;
    var bool bOneHanded;
    // Independent forearm hardware, with no gun grip or hand bones in its rig.
    var bool bWristEquipment;
    // Sidearms brace at the authored grip without steering from wrist spacing.
    var bool bPistolBrace;
    // A braced sidearm whose stock support hand holds the barrel, not the
    // firing hand (the Blunderbuss): that grip steers the aim as a long gun's
    // fore-end does, and it is not swung like a wrap (#215).
    var bool bForegripSupport;
    // Use the authored primary wrist as the controller grip frame. This is
    // independent of barrel geometry and keeps a canted grip physically aligned.
    var bool bPrimaryWristAim;
    // Some rigs place the support wrist beside/below the primary wrist rather
    // than along the bore. Aim those two-hand profiles along the bore while
    // retaining the authored wrist positions and rotations for attachment.
    var bool bTwoHandBoreAim;
    var bool bUseSharedPistolBrace;
    var bool bGripAltFire;
    // 0 none, 1 persistent trigger mode, 2 one-shot secondary, 3 held secondary.
    var byte AlternateKind;
    var string PrimaryModeLabel, AlternateModeLabel;
    var bool bPhysicalMelee;
    var bool bPhysicalDualGauntlets;
    // Some two-hand axe rigs author the right hand above the left on the
    // shaft. Physical placement uses the lower authored hand as its primary.
    var bool bPhysicalLowerHandlePrimary;
    // The Compound Bow holds its riser with the authored left wrist.
    var bool bLeftHandPrimary;
    var vector MeleeHeadStart, MeleeHeadEnd;
    var float MeleeRadius;
};

var array<VRWeaponProfile> WeaponProfiles;
var int ActiveProfile;

// A profile is authored against one exact first-person rig. A subclass inherits
// it only after that subclass has been confirmed to keep the same grip bones,
// muzzle sockets and idle animation, and every confirmed pair is listed here.
struct VRProfileAlias
{
    var name SubclassName;
    var name ProfileClassName;
};

var array<VRProfileAlias> AuditedSubclasses;

// FindWeaponProfile by class, remembered: it is asked many times a frame
// (pouches, holsters, presenters) and otherwise compares every profile name
// and the audited subclass list each time. Dropped if the table is resized.
struct VRProfileLookup
{
    var class<KFWeapon> Cls;
    var int Index;
};
var transient array<VRProfileLookup> ProfileLookups;
var transient int ProfileLookupTableLength;

// AkimboPouches/TwoFirearmsHeld for the hands' current items (pouch placement
// asks several times a frame); recomputed when either hand's item changes.
var transient KFWeapon PouchHeldLeft, PouchHeldRight;
var transient byte bPouchHeldKnown, bPouchAkimbo, bPouchTwoFirearms;

// Controller fit profiles. FirearmAimPitch/Yaw/RollDegrees are `var config`, so
// their class defaults are whatever the INI last saved - reading
// class'VRHandsBridge'.default.FirearmAimPitchDegrees returns the user's own
// current override, not a profile default, and "reset to default" that way is a
// no-op. These entries are deliberately NOT config, so they keep the compiled
// profile fit and can restore it.
// The Quest 2 numbers are the conversion documented in docs/CONTROLLER_PROFILES.md:
// SteamVR's Quest 2 raw-to-aim rotation is -39.4 degrees and the user's authored
// KF1 firearm grip is -48, so the residual KF2 correction is -8.6 degrees of
// local pitch. Neutral is the uncorrected OpenXR aim pose.
// This is an explicit user preset, not headset autodetection: the adapter does
// not currently report the live OpenXR interaction profile to script.
struct VRControllerFitProfile
{
    var name ProfileId;
    var string Label;
    var float FirearmPitchDegrees;
    var float FirearmYawDegrees;
    var float FirearmRollDegrees;
};

var array<VRControllerFitProfile> ControllerFitProfiles;
// Explicit user preset. Config, so an unset or unknown value falls back to the
// first compiled profile rather than to whatever the fit happens to be now.
var config name ActiveControllerFitProfile;

var KFPlayerController PC;
var KFPawn_Human Human;
// Set by VRPhysicalCrouch while a lowered headset owns the stock crouch. The
// player's real head already carries the drop, so the eye is held at standing
// height; CrouchEyeLift only decays after exit so the stand-up eases out.
var bool bPhysicalCrouchEye;
var float CrouchEyeLift;
var VRHandState Hands[2];
// Flat native ingress; hand ownership and interactions live in Hands[].
var vector LeftPosition, RightPosition, HeadPosition;
var float LeftGripValue, RightGripValue;
var float LeftTriggerValue, RightTriggerValue;
var rotator LeftRotation, RightRotation, BodyRotation;
// Full tracked orientation for presentation; never substituted for firearm aim.
var rotator NativeHeadRotation, NativeLeftGripRotation, NativeRightGripRotation;
var int NativeValidMask, NativeGripMask, NativeTriggerMask, NativeButtonMask;
// Only the explicitly opted-in offline reload observer releases native replay.
// Ordinary play never reads this field and never enables synthetic input.
var int NativeReplayReady;
// Explicit offline replay suite epoch. Zero preserves single-case playback.
var int NativeReplayCase;
// World wrist goals for the existing explicit native reload diagnostic ingress.
// Version 1 remains the network 9mm case; versions 2 and 3 are isolated offline input.
var int ReloadCaseEnabled, ReloadCaseTrigger, ReloadCaseButton, ReloadCaseGrip, ReloadCaseSample;
var vector ReloadCaseLeftPosition, ReloadCaseRightPosition;
var rotator ReloadCaseLeftRotation, ReloadCaseRightRotation;
var int ReloadCaseControlVersion, ReloadCaseTriggerMask, ReloadCaseGripMask, ReloadCaseValidMask;
var int ReloadCaseLeftButtons, ReloadCaseRightButtons;
// Version 3 (scripted replays): stick X/Y per hand and a body-relative head goal.
var vector ReloadCaseLeftStick, ReloadCaseRightStick;
var rotator ReloadCaseHeadRotation;

var int NativeConnection;
var int NativePhysicalButtonMask, NativePhysicalButtonActiveMask, NativeIndependentHands;
var int NativeStickClickMask, NativeStickClickActiveMask, NativeHapticMask;
var float NativeHapticStrength, NativeHapticDuration;
var config float HapticStrength;
var config float GrenadeZoneScale, AmmoPouchScale;
// Independent requests for interactions with different feedback in each hand.
// Native consumes this lane alongside the legacy shared pulse, then clears it.
var int NativeHandHapticMask;
// Capability handshake is set only when the native pre-animation hook calls
// ReloadAudioHookGate. Older adapters leave stock notifications untouched.
var bool bReloadAudioHookReady, bReloadAudioOwned;
var float NativeLeftHapticStrength, NativeLeftHapticDuration;
var float NativeRightHapticStrength, NativeRightHapticDuration;
// Boxing-glove bell cues for the native adapter to play (VRBoxingGloves BELL_*);
// it clears the mask once played.
var int NativeBellRequest;
// Hands that just fired or struck (native recoil and physical melee); VRHitHaptics consumes it.
var int NativeStrikeMask;
var VRHitHaptics HitHaptics;
var int NativeControlsEnabled, NativeWeaponReady;
// Set while a stock GFx menu (trader, pause, popup) owns input. Native blanks
// the stock gamepad pad on it, independent of its render-side menu state.
var int NativeMenuInputBlocked;
// Refreshed at the native viewport boundary, including while game Tick is paused.
var int NativeMenuActive, NativeMenuContextValid;
var Object NativeMenuTarget;
// Native scopes these display/viewport changes around rendering only. The
// manager and its widgets retain focus, purchases, callbacks and movie state.
var int NativeMenuRenderStage;
var KFGFxMoviePlayer_Manager MenuRenderManager;
var KFGFxMoviePlayer_HUD MenuRenderMovieHUD;
var GameViewportClient MenuRenderViewport;
var HUD MenuRenderHUD;
var GFxObject MenuRenderRoot, MenuRenderHUDRoot;
var bool bMenuRenderRootVisible, bMenuRenderHUDVisible, bMenuRenderShowHUD;
var bool bMenuRenderManagerDisable, bMenuRenderManagerCapture;
var bool bMenuRenderHUDDisable, bMenuRenderHUDCapture;
var bool bMenuRenderViewportDisable, bMenuRenderViewportCaptured;
var int NativeHudMask, NativeHudDetail, HudWeaponMask;
// Lock-on weapon whose protected LockedTargets native copies into LockTarget0-5.
var KFWeapon LockSource;
var Pawn LockTarget0, LockTarget1, LockTarget2, LockTarget3, LockTarget4, LockTarget5;
var int NativeLockCount;
var float HudTrackingTime;
var vector HudStatusPosition, HudLeftAmmoPosition, HudRightAmmoPosition, HudAlertPosition;
var rotator HudStatusRotation, HudLeftAmmoRotation, HudRightAmmoRotation, HudAlertRotation;
var vector HudStatusSize, HudLeftAmmoSize, HudRightAmmoSize, HudAlertSize;
var VRSpatialHUD SpatialHUD;
var VRMagazineAuthority MagazineAuthority;
var bool bSpatialHUDInitFailed;
var int NativeGripActiveMask, NativeTriggerActiveMask, NativeButtonActiveMask;
var int ArmedButtons;
var int LatchedXAction;
var int PreviousButtons;
var int WeaponHand;
// Explicit user preset, not automatic controller detection. See
// docs/CONTROLLER_PROFILES.md for the saved KF1/SteamVR Quest 2 conversion.
// The pinned compiler ignores config values in defaultproperties. The launcher
// seeds missing INI keys for this user's Quest 2 fit, preserving explicit edits.
var config bool bUseQuest2GripProfile;
// Set by the CAPTURE SEATED / STANDING tiles. Standing play in a STAGE space
// stands the view at the player's real eye height over the pawn's floor
// (HeadAim::SetFloorEye); seated play uses the pawn eye plus SeatedEyeOffset.
var config bool bSeatedPlay;
// Centimetres relative to the stock pawn eye; only applied in seated mode.
var config float SeatedEyeOffset;
var float NativeSeatedEyeOffset;
// Turn stick down to the rim toggles crouch (VRPhysicalCrouch.bButtonCrouch).
var config bool bStickCrouch;
var float NativeFloorEyeHeight; // metres above the pawn floor, 0 = fixed eye
var config float FirearmAimPitchDegrees;
var config float FirearmAimYawDegrees, FirearmAimRollDegrees;
// Where the wrist joint sits relative to the OpenXR grip origin (the palm
// centroid) on a Quest 2 controller, in the right hand's aim frame; the adapter
// mirrors it for the left hand. Every consumer of LeftPosition/RightPosition
// treats that point as the wrist, so without it the drawn hands and held guns
// sat a palm forward and inboard of the real ones. It is controller geometry,
// so it follows bUseQuest2GripProfile, not the aim-fit preset (RAW OPENXR AIM
// keeps it). Derivation: docs/CONTROLLER_PROFILES.md.
var vector Quest2WristOffset;
// The player's own nudge on that offset (calibration HAND FIT). Unseeded, so
// it starts at zero on top of the measured value.
var config vector HandWristAdjust;
// Read by the adapter before it publishes the hand positions (RefreshEyeBase).
var vector NativeWristOffset;
// Calibration ALIGN MARKERS: draws the tracked and drawn hand frames and the
// reload/grenade targets each frame, for touching the controllers together.
var bool bAlignmentMarkers;
var config float SpatialMenuDistance, SpatialMenuHeight, SpatialMenuScale;
// Persistent top HUD: soft comfort anchoring is the default; mode 1 keeps it
// screen-stable for accessibility. The launcher supplies safe initial values.
var config int TopHudFollowMode;
var config float TopHudDistance, TopHudHeight, TopHudScale;
var config float TopHudYawDeadZoneDegrees, TopHudPitchDeadZoneDegrees, TopHudTranslationDeadZone;
var config float TopHudDetailLookDegrees;
var config bool bWeaponAmmoReadouts;
var config bool bDamagePopups;
// Scope quality (#212): render scope glass on one frame in two at 80 FPS or more.
var config bool bPerformanceScopes;
var config float WeaponAmmoReadoutScale, WeaponAmmoReadoutForward, WeaponAmmoReadoutHeight;
var config bool bWristwatchHUD;
var config vector WristwatchOffset;
var config rotator WristwatchRotation;
var config float WristwatchScale;
var float NativeHeadHeight, NativeStandingHeight;
var int NativeHeadTracked, NativeCalibrationEpoch, NativeHudSuppressMask;
var VRCalibrationPanel CalibrationPanel;
// VR Training, the guided first-launch walkthrough (VRSessionUI starts it).
var VRTraining Training;
var config vector ChestGrenadeOffset;
// True: torso-local visible centre. False: legacy mesh-pivot offset.
// The launcher seeds new defaults; unmarked saved calibration stays legacy.
var config bool bChestGrenadeCentered;
// Session-only choice written into the launcher's isolated config.
var config bool bApplyVRRenderSettings;
var config bool bDisableRenderSettingsCache;
var config bool bVRPostProcessAA;
// Retain the stereo-unsafe screen/lens/noise effects for an A/B comparison.
var config bool bVRScreenEffects;
var VRRenderSettings RenderSettings;
var KFWeapon ActiveWeapon;
var KFWeapon LoggedContentPendingWeapon;
var float OriginalViewRecoil, OriginalSuppressionViewRecoil;
var float OriginalDoubleBarrelKickMomentum;
var bool bOriginalForceAttachmentsInTick;
var bool bOriginalAdditiveMoveAnim, bOriginalWeaponTilt;
var bool bWeaponMotionConfigured, bIdlePoseFrozen;
var KFSkeletalMeshComponent Arms;
var SkeletalMesh FloatingHandsMesh;
var MaterialInterface FloatingHandsMaterial;
var MaterialInstanceConstant BakedHandsMaterial;
var AnimTree ArmsTree;
var AnimNodeSequence IdlePose;
var VRFreeHandPose FreeHandPose;
var SkelControlSingleBone WristIK[2];
var PhysicsAsset OriginalFreeHandsBoundsAsset;
var bool bOriginalFreeHandsFixedBounds, bOriginalFreeHandsParentBounds, bOriginalFreeHandsPhysicsInstance;
var bool bRiotShieldRaised;
var KFWeap_SMG_G18 RiotShieldWeapon;
// Gripping hands use the weapon's attachment graph. The independent wrist
// solvers below are only visible for free hands.
var KFSkeletalMeshComponent AttachedHands[2];
var name AttachedHandBones[2];
// Pistol-brace presentation (VRPistolBracePresentation): each attached hand's
// wrist, knuckle pivot and elbow in its attachment frame, its attachment to
// the gun bone, and the smoothed visual swing currently applied.
var vector BraceWristLocal[2], BracePivotLocal[2], BraceElbowLocal[2];
var vector BraceAttachPosition[2];
var quat BraceAttachRotation[2];
var byte BraceFrameReady[2], BraceApplied[2];
// Set once the unused hand of this attachment has been found visible again.
var byte OtherHandRevealLogged[2];
var float BraceAngle[2], BraceTime[2];
var float BraceFaceClearance, BraceMaxCorrection, BraceSmoothTime;
var vector GripInWeapon[2];
var quat GripRotationInWeapon[2];
var vector SupportGripOffsetInWeapon[2];
var quat SupportGripRotationInWeapon[2];
var vector IdleRootPosition;
var quat IdleRootRotation;
var bool bReadyPoseSettling;
var bool bSprintPoseSettling;
var quat LastTwoHandCorrectionQ;
var float TwoHandReleaseTime;
var float TwoHandEngageTime;
var quat TwoHandEngageFromQ;
var bool bWasTwoHandedAim;
var bool bTwoHandReleaseSmoothing;
var vector SupportAimReference;
var quat SupportAimBaseQ;
var int SupportAimPrimaryHand;
var int SupportAimCalibrationEpoch, SupportAimRoomSpaceEpoch;
// Hand-space recoil kick: one impulse per shot along the bore, applied over
// 45 ms and recovered over a weight-dependent 0.15-0.6 s (AS2 feel).
var float RecoilKick, RecoilKickFrom, RecoilKickPeak, RecoilKickStart, RecoilKickRecover;
var int LastKickShotCount;
// Authored roles are independent of physical hand indices. KF2's stock assets
// author right=primary, left=support; future left-hand profiles retarget these.
var vector PrimaryGrip, SupportGrip;
// Native profile-root coordinates, sampled from the stock Idle rig. Each
// presenter caches its own weapon's line when its grip is calibrated.
var vector MeasuredSightOrigin, MeasuredSightDirection;
var bool bMeasuredSightLine;
// 0 fixed measured line, 1 literal muzzle/bore, 2 front reference parallel to
// the current shot bore (the Compound Bow's independently drawn arrow).
var byte SightLinePolicy;
var name MeasuredSightBone;
var vector SupportGripOffset;
var quat SupportGripRotation;
var bool bCalibrated, bNativeEnabled;
var KFSkeletalMeshComponent GripPoseMesh;
var array<AnimSet> SupportPoseAnimSets;
var bool bGripReferenceChecked;
var rotator FireRotation;
var vector FireLocation;
var vector LaserMuzzleLocation;
var bool bSentinelControllerHidden;
var rotator LaserMuzzleRotation;
var PointLightComponent HandFillLight;
var int NativePresentationCapture;
var int NativeKeepWorldDepth, NativeDepthSupported;
var array<MaterialInterface> OriginalWeaponMaterials;
var ESceneDepthPriorityGroup OriginalWeaponDepthGroup, OriginalWeaponOwnerDepthGroup;
var bool bOriginalWeaponOwnerDepth, bOriginalWeaponOccluder;
var float OriginalWeaponFOV;
var KFSkeletalMeshComponent OriginalFreeHandsOccluderMesh;
var bool bOriginalFreeHandsOccluder, bOriginalFreeHandsBoneMotion;
var VRCartridgeRendering CartridgeRendering;
var VRReloadMeshPresentation ReloadMeshPresentation;
var VRVampireReloadAuthority VampireAuthority;
var VRCompoundBowAuthority BowAuthority;
var int NativeBowVersion, BowRequest;
var int VampireRequest;
var int PairedReloadRequest;
var KFWeapon PairedReloadItems[2];
var int PairedReloadRequests[2];
// Acting-item perk context (VRPerkContext). Native brackets stock perk
// evaluation with NativePerkFire/Damage/Movement and NativePerkEnd.
var VRPerkContext PerkContext;
var KFWeapon SentGripItem[2];
var int SentGrip[2];
var float SentGripTime;
// Published for the native reload-mesh pop: the spare-load bone indices in
// composed order (element 0 is the magazine itself, the rest are the rounds
// riding it) and the 0.01 -> 1.18 -> 0.95 -> 1.00 scale over the first
// 0.24 s of a reload. Scale 0 means no pop is in flight.
var float NativeReloadMagScale;
var int NativeReloadMagBones[8];
var int NativeReloadMagBoneCount;
var VRAF2011Barrels AF2011Barrels;
var VRRiotShield RiotShield;
var VRPhysicalMelee PhysicalMelee;
var vector WeaponBlockResponse;
var float WeaponBlockResponseUntil;

var VRPhysicalBash PhysicalBash;
var bool bCarrySupportGrip;
var int PoseCount;
var bool bFreeHandPoseNeedsUpdate;
var float PlacedMuzzleDistance, PlacedRootError;
var int ReplayCapture;
var config bool bWeaponLasers;
var VRWeaponLaser WeaponLaser;
var bool bControlsLogged;
var int JumpBindIndex, UseBindIndex;
var VRFlamePresentation FlameRendering;
// Latest posed reload/recovery/mechanism hand per side (see NoteDrawnHand).
var VRReloadHandPose DrawnHandPoses[2];
var VRM14Scope M14Scope;
// Breacher Deadbolt forearm art over its stock nailgun rig; None for every other weapon.
var VRDeadboltPresentation Deadbolt;
// Breacher Ripcord cable, yank and catch over its stock crossbow rig; None for every other weapon.
var VRRipcordPresentation Ripcord;
var VRM14Laser M14Laser;
var vector NativeBackBlastLocation;
var rotator NativeBackBlastRotation;
var int NativeBackBlastReady;
// The per-item registry is opt-in during the engine-isolation proof. Production
// input/placement remains on the existing path until that gate is verified.
var VRHeldInventory HeldInventory;
var config bool bIndependentHands, bToggleGrip;
var config bool bHoldSupportGrip;
var config bool bSupportHandCarry;
var config bool bBodySlotsEnabled; // Body holsters (VRBodySlots), off by default.
// Physical-stock option: the primary controller alone aims/anchors firearms.
// Support ownership, sighted handling and braced recoil remain grip-driven.
// False also preserves the existing alignment for profiles missing this key.
var config bool bDisableSupportHandAim;
// R61: on a gun whose launcher or shotgun has its own trigger (R59), True
// fires that secondary only from its trigger grip; the gun hand's A/X +
// trigger then fires the rifle. False (and a profile missing the key) keeps
// the modifier route too, the default.
var config bool bLauncherTriggerOnly;
// Hold-to-grab for empty hands: grip a real physics body on an ordinary zed
// or a corpse. Prototype gate; see docs/ZED_PHYSICS_GRAB_ROADMAP.md.
// Shared launch defaults enable this; saved booleans remain authoritative.
// Solo only; multiplayer admission stays closed.
var config bool bZedGrabEnabled;
var config int ZedGrabSettingsRevision;
// Opt in to B&S-style interactions; missing preferences retain old melee.
var config bool bExperimentalInteractions;
// Experimental features (#210): the parent switch and its children. Arm loss
// follows the host online; Solo and a listen host use these live.
var config bool bExperimentalFeatures, bLivingArmLoss;
var array<KFPawn_Monster> PendingArmLoss;


// Struck Zeds stick on the fist for a few frames (VRHitStop).
var config bool bMeleeHitStop;
// Debug view: draw each held melee weapon's live hit volumes (VRPhysicalMelee
// .DrawHitVolumes). Off unless set in the ini or a replay's set line.
var config bool bMeleeDebugDraw;
// Melee physicality A/B switches (docs/MELEE_PHYSICALITY_IMPLEMENTATION_PLAN.md).
// Each names the old behaviour, so a missing ini key keeps the new one on.
var config bool bLegacyMeleeHaptics, bLegacyMeleeDamageCurve, bLegacyMeleeEdge, bLegacyMeleeCorpseTouch;
var config bool bLegacyMeleeWeight, bLegacyMeleeHitReaction, bLegacyMeleeParry, bLegacyMeleeDismemberGate;
var config bool bLegacyMeleePalmShove, bLegacyMeleeImpactReaction, bLegacyMeleePommel, bLegacyMeleeWallStop;
var config bool bLegacyMeleeSlidingGrip, bLegacyMeleeGrabEscape, bLegacyMeleeStab, bLegacyMeleeGrapplePose, bLegacyMeleeRegionGrab;
// Experimental B&S standing holds (VRSM_StandingHold). Off unless set; the
// fallback is the knockdown hold.
var config bool bExperimentalStandingHolds;
// Melee item 15: gripped Zed parts settle into the palm (VRBodyHold.SeatInPalm).
var config bool bLegacyMeleePalmSeat, bLegacyMeleeGhostHand, bLegacyMeleeRubbing, bLegacyMeleeArmPin;
// B&S rubbing texture (CollisionInstance stay effects, Game.json haptics
// rubbingPeriod 0.02 m at 0.8): a weapon dragged along a wall ticks once per
// RubPeriod uu of sliding travel, at a strength set by the sliding speed over
// collisionStayVelocityRange 0.25-3 m/s.
var float RubPeriod, RubIntensity, RubMinSpeed, RubMaxSpeed;
var float WallRubTravel;
var vector WallRubPoint;
var bool bWallRubbing;
var KFSkeletalMeshComponent GhostHand;
var MaterialInstanceConstant GhostMaterial;
var float GhostAlpha, GhostMinGap, GhostMinAngle, GhostFadeRate, GhostVisibility;
// Visible melee weapon weight (VRWeightFollower); one per presenter.
var VRWeightFollower WeightFollower;
// Riot Shield guard (G8): when it was last stated, and its half cone (70 degrees).
var float RiotShieldGuardSent;
var int RiotShieldGuardHalf;
// The local guard, only where the stock controller is in use (RequestNetworkGuard).
var VRGuardState LocalGuard;
// Item 14: the held melee weapon's head was stopped by world geometry.
var bool bMeleeWallContact;
// Item 16: support-hand travel along the shaft (uu) and the bound hand's
// attachment frame it slides from.
var float SupportSlide[2], AttachedSlide[2];
// Reverse grip (Kvasir94 2026-11-09, #227 follow-up): holding the trigger on the
// hand holding a class knife or the Katana spins it into a reverse grip until
// release. The weapon turns ReverseAngle degrees about its axis through
// ReversePivot (both in root-bone space) relative to both hands; everything
// that reads a grip in weapon space reads it through ReversedGripPoint and
// ReversedGripRotation. The knives follow the stock twirl (WEP_1P_CommandoKnife
// Guncheck_v3 frames 33-46: about weapon +Y, round a point on the handle,
// edge in); the Katana follows its stock blood wipe's turn (Clean_NoBlood
// frames 0-10, about -Y, its edge direction: edge out) stretched to a half
// turn, round its primary hand or the middle of both hands when two-handed.
var byte ReversePhase; // 0 forward, 1 turning to reverse, 2 reversed, 3 turning back
var float ReverseAngle, ReverseClock, ReversePivotAlpha, ReverseLastTime;
var quat ReverseQ;
var vector ReversePivot;
var array<float> ReverseInDegrees, ReverseOutDegrees, KatanaInDegrees, KatanaOutDegrees;
var float ReverseFrameTime, KatanaFrameTime;
var vector KnifeReverseAxis, KnifeReversePivot, KatanaReverseAxis;
var name KnifeTwirlClip;
var byte bReverseAttached[2];
var vector AppliedReverseRel[2];
var rotator AppliedReverseRot[2];
var int AttachedFingerFrame[2];
var vector AttachedRelative[2];
var rotator AttachedRotation[2];
var float SupportSlideRate, SupportSlideMinGap, SupportSlideHeadGap;
// Melee spec M26: how far down the Scythe's snath a hand may slide (uu).
var float ScytheSlideFar;
// Melee plan Q10 (#227): on long two-handed melee weapons the weapon hand can
// slide too. With the support hand held still on the shaft, moving the weapon
// hand along it chokes up or down; the weapon swings from where both hands
// are. PrimaryGrip = SlideBasePrimaryGrip + the shaft axis x PrimarySlide.
// Either hand settles into its stock grip within SlideSnap of it.
var vector SlideBasePrimaryGrip, PrimarySlideWritten, PrimarySlideLast[2];
var float PrimarySlide, PrimarySlideStill, PrimarySlideMove, SlideSnap;
var bool bPrimarySlideSeeded;
// Empty fists wear boxing gloves: a far stronger punch and a ringside bell on
// the trigger charge (VRBoxingGloves). PRACTICE AND TOOLS page.
var config bool bBoxingGloves;
// Optional exaggerated body throws; ordinary throws retain a sense of weight.
var config bool bSuperStrength;
// Optional hands-on reloads for supported guns (VRInteractiveReload), toggled
// on the VR CONTROLS page. Off keeps the stock button reload.
var config bool bInteractiveReloads;
// Local visual guidance only. Keep the player's choice while reloads are off;
// insertion assistance, ammunition, audio and haptics never depend on this.
var config bool bReloadHints;
// Optional X/A removal even when the installed magazine is full.
var config bool bAllowFullMagazineEject;
// Spec R27: taking a fresh magazine from the pouch releases one still seated.
// Off (the default), the seated magazine stays until the player releases it.
var config bool bGrabReleasesMagazine;
// The launcher turned saved choices on once when the default changed (#157).
var config int MagazineReleaseSettingsRevision;
// The launcher aligned a saved reload style's magazine options once (R43).
var config int ReloadStyleAlignmentRevision;
// With interactive reloads: real round handling for closed-bolt magazine guns
// (VRWeaponRuntime.RealisticAmmo). A pulled magazine keeps the chambered
// round(s) and loses its own; a tactical reload holds the magazine plus the
// chamber. Off keeps stock KF2 counting: nothing fires with the magazine out.
var config bool bRealisticAmmo;
// Legacy bRealisticAmmo migrates once; these preferences stay independent.
var config int AmmoRuleSettingsRevision, ReloadPreset;
var config bool bKeepChamberedRound, bLoseReloadAmmo, bRecoverMagazineAmmo;
var config bool bFreeWeaponCycling;
var config bool bWorldWeaponDrops, bAllowOtherWeaponPickup, bWorldDropRadialRecall;
// Point an open hand at a floor pickup, squeeze, flick (VRGravityPull). On
// unless disabled: the SDK does not import config defaults.
var config bool bDisableGravityPull;
var config int WorldDropReturnPolicy;
var config float WorldDropReturnSeconds;
// Authority-side budget of rounds removed magazines took, per weapon (solo).
var array<KFWeapon> MagazineBudgetWeapons;
var array<int> MagazineBudgetRounds;
// A faster-reloading perk widens the two-hand magazine magnet up to 1.6x
// (VRInteractiveReload.MagnetScale). An independent, opt-in reload-menu option.
var config bool bPerkReloadMagnet;
// SPRINT WHILE RELOADING, stored inverted so an unseeded profile keeps the
// shipped default (running continues through physical reload sessions).
// On, a reload pauses the run as stock Reloading does; it resumes after.
var config bool bReloadStopsSprint;
// EMPTY TRIGGER RELOADS (physical reloads): on, an empty trigger starts the
// reload exactly as X/A would, for every physical family; off (the unseeded
// value), it clicks and X/A or the pouch reloads. Reload-style changes preserve
// this choice; button reloads retain stock empty-trigger behavior.
var config bool bEmptyTriggerReloads;
var config bool bUnlockDeferredReloads;
// Per-weapon sight references converge the shot direction at 20m. Profiles
// with no iron/optical aiming convention explicitly retain literal bore aim.
var config bool bSightLineConvergence;
// Optional, off by default: aim the muzzle at the point the sight line meets,
// so tracer, Zed Time projectile and hit all land under the sights at any
// range. Overrides bSightLineConvergence while on; turning it off restores it.
var config bool bSightPointAim;
// Legacy holster layout, relative to head minus 42 UU. Read only when
// BodyHolsterOffsets is unset; BodyHolsterOffset() converts it.
var config array<vector> BodySlotOffsets;
// Holster layout in the shared body frame (VRBodySlots.DefaultOffsets order).
var config array<vector> BodyHolsterOffsets;
// HOLSTER FIT, per slot, placed by hand in the VR menu: the grab point and the
// hand's rotation, both in the body frame. A zero offset means "not placed"
// (the neck pivot itself is never a holster) and keeps the default.
var config array<vector> HolsterFitOffsets;
var config array<rotator> HolsterFitRotations;
// Per slot: 0 body, 1 left forearm, 2 right forearm (the offset and rotation
// are then in that wrist's frame); and the model's size (0 = the default).
var config array<byte> HolsterFitAnchors;
var config array<float> HolsterFitScales;
// After the syringe or knife goes back to its slot (or a grenade is thrown),
// hand back the gun that was put away to take it. Off: it stays holstered.
var config bool bHolsterRestoreGun;
// A one-handed gun a selector draws into a hand becomes that hand's hip item.
var config bool bPickedPistolsTakeHolsters;
// Off: one shared ammo pouch unless a pistol is in each hand (AmmoPouchPosition).
// On: the old per-hand hip pouches always.
var config bool bPerHandPouches;
// HOLSTER FIT of the akimbo pouches. Off (the default): placing either one
// also places the other, mirrored across the body's centre line
// (MirrorAkimboPouch). On: each keeps its own placement.
var config bool bSeparateAkimboPouches;
// HOLSTER FIT indices of the pouches, after the holsters (0-5) and grenade (6).
const POUCH_SHARED = 7;
const POUCH_LEFT = 8;
const POUCH_RIGHT = 9;
var vector SharedPouchDefault;
var float SharedPouchSpread;
// The hover ring per holster group (0 long guns, 1 sidearms, 2 syringe,
// 3 knife, 4 grenade): VRBodySlots palette colour, brightness and size in
// percent, and whether it shows (0 the default, 1 on, 2 off).
var config array<byte> HolsterRingColors, HolsterRingModes;
var config array<int> HolsterRingBrightness, HolsterRingSizes;
var byte DefaultRingColor[5], DefaultRingOn[5];
var int DefaultRingBrightness[5], DefaultRingSize[5];
const RING_GROUPS = 5;
// Knife tilt: the knife (hand and blade, so its cutting edge too) turned
// forward about the controller's right axis by this many degrees, so a
// natural wrist cuts. Negative tilts it back.
var config float KnifeTiltDegrees;
// The magazines shown in the ammo pouch, in percent of their real size (0:
// DefaultPouchMagazineSize). Their grab reach grows by half as much.
var config int PouchMagazineSize;
// B and A pressed together open one wheel for both hands (off: not at all;
// Y and B keep their own wheels either way).
var config bool bNoSharedWheel;
var int DefaultPouchMagazineSize;
// Belt pouch fit in the body frame; positive Y widens both hip offsets.
var config vector AmmoPouchAdjustment;
// Shared body frame for holsters, the chest grenade and the dosh pocket; see
// BodyYaw. The neck pivot sits this far below the eyes along the head's up axis.
var rotator BodyFrameYaw;
var bool bBodyFrameValid;
var float BodyNeckLength;
var config array<name> SelectorFavorites;
var config bool bControllerRelativeMovement;
var config int MovementHand, PreferredWeaponHand;
// Comfort locomotion. 0 keeps the stock stick walk; 1 replaces it with
// teleport. Range and recharge are set against SprintSpeed rather than
// GroundSpeed: a teleport slower than the legs it replaces is a handicap, and
// the kite a raged Fleshpound demands stops being playable.
var config int LocomotionMode;
// Reach and recharge are shipped tuning, not preferences: no menu sets them,
// so a value found in a profile was always an older preset that outlived its
// release (the 650 UU sprint-parity hop survived every later retune and was
// what the 2026-09-26 playtest felt as "short and abrupt"). They are set in
// ValidateTeleportPreferences and never read from or saved to the ini.
var float TeleportRange, TeleportSustainedSpeed;
var float TeleportMinCooldown, TeleportMaxCooldown;
var config float TeleportAscentLimit, TeleportDescentLimit, TeleportNavRadius;
var config bool bTeleportArrivalFacing;
// Degrees added to the movement hand's grip pitch before the arc is thrown, for
// controllers whose grip pose sits low at a relaxed wrist.
var config float TeleportAimPitch;
var config float BlinkOutSeconds, BlinkInSeconds, BlinkScale;
var float NativeBlinkFX;
var int NativeTeleports, NativeTeleportRefused;
var bool bTeleportPreferencesValidated;
var int NativeStickActiveMask;
var float LeftStickX, LeftStickY, RightStickX, RightStickY;
var int NativeSelectorCapture;
var float NativeMoveX, NativeMoveY, NativeTurnX;
var VRHandInventory HandInventory;
var VRInventoryFocus InventoryFocus;
var int NativeFocusRequested;
var float NativeFocusScale;
var float NativeFocusFX;
// A presenter owns all legacy calibration/motion/laser fields for one item.
// Only the root bridge receives native input and owns the neutral wrist rig.
var VRHandsBridge RootBridge;
var VRWeaponRuntime PresentedItem;
// Ballistic scopes never invoke sight transitions, animation or FOV APIs.
var int NativeHandlingEnabled, NativeHandlingScopes, NativeHandlingRestores, NativeHandlingFault;
// Projectiles whose stock world-Z toss was taken back off after spawn.
var int NativeTossSuppressions;
var int CameraComfortCorrections;
var int CosmeticBloodLensRemovals;
var vector NativeEyeBase, RoomMoveRequested, RoomMoveAccepted;
// Controller wrist coordinates without the moving head/room reference origin.
// Local kinematics only; valid bits are cleared with the ordinary XR sample.
var vector NativeRoomLeftPosition, NativeRoomRightPosition;
var rotator NativeRoomLeftRotation, NativeRoomRightRotation;
var int NativeRoomMotionMask, NativeRoomSpaceEpoch;
var int NativeWorldDropVersion;

// Metres the rendered head and hands may lean past the pawn's capsule; read
// by the native adapter every frame (HeadAim BoundRoomView). 5 cm normally.
// Widened toward ZedLeanMetres while a living Zed is pressed against the
// player, so a lunge reaches into it instead of stopping capsule to capsule,
// but never nearer a wall than LeanWallMargin. See UpdateLeanAllowance.
var float NativeLeanAllowance;
var float ZedLeanMetres, ZedContactGap, LeanWallMargin;
var int NativeRecenterRequested;
// Set to 1 by the native adapter only while the -PromoEvents highlight log is
// on; every NativePromoAction call site checks it first, so nothing runs otherwise.
var int NativePromoEvents;
// Highlight log action ids for NativePromoAction.
const PROMO_RELOAD = 1;
const PROMO_GRAVITY_PULL = 2;
const PROMO_GUN_RELEASE = 3;
const PROMO_GUN_CATCH = 4;
const PROMO_ZED_GRAB = 5;
const PROMO_ZED_THROW = 6;
const PROMO_PARRY = 7;
const PROMO_GRENADE_THROW = 8;
const PROMO_TOMAHAWK_RECALL = 9;
const PROMO_WELDER_TAKEN = 10;

// Native calls this before eye-target resize, at the controller tick boundary.
// Applying renderer settings during viewport Draw can retain the old Canvas
// backbuffer reference and make the resize fail. No work in passive/replay mode.
// Never store an effective server refusal in the player's solo preference.
// Passive, process-local observations for the explicitly loaded replay owner.
// The playable path has no binding and never calls a diagnostic object.
delegate int OnReloadAudit(string FunctionName, string Phase, KFWeapon W,
    string Action, string Accepted, string Receipt, optional int Call, optional string Detail)
{ return 0; }

function int ReloadAuditTransition(string FunctionName, string Phase, KFWeapon W,
    string Action, string Accepted, string Receipt, optional int Call, optional string Detail)
{
    if (NativeConnection != 2 || WorldInfo == None || WorldInfo.NetMode != NM_Standalone) return 0;
    return OnReloadAudit(FunctionName, Phase, W, Action, Accepted, Receipt, Call, Detail);
}

simulated function QueueHandHaptic(int Mask, float Strength, float Duration)
{
    if (!(Strength > 0 && Strength <= 1 && Duration > 0 && Duration <= 1)) return;
    Mask = Mask & 3;
    if ((Mask & 1) != 0)
    {
        if ((NativeHandHapticMask & 1) == 0)
        { NativeLeftHapticStrength = 0; NativeLeftHapticDuration = 0; }
        NativeLeftHapticStrength = FMax(NativeLeftHapticStrength, Strength);
        NativeLeftHapticDuration = FMax(NativeLeftHapticDuration, Duration);
    }
    if ((Mask & 2) != 0)
    {
        if ((NativeHandHapticMask & 2) == 0)
        { NativeRightHapticStrength = 0; NativeRightHapticDuration = 0; }
        NativeRightHapticStrength = FMax(NativeRightHapticStrength, Strength);
        NativeRightHapticDuration = FMax(NativeRightHapticDuration, Duration);
    }
    NativeHandHapticMask = NativeHandHapticMask | Mask;
}

simulated function int ReloadAudioHookGate()
{
    bReloadAudioHookReady = true;
    return (bReloadAudioOwned || bInteractiveReloads || bFreeWeaponCycling) ? 1 : 0;
}

simulated function BeforeReloadAnimation(KFWeapon W, name Sequence)
{
    if (HandInventory == None || HandInventory.Input == None || HandInventory.Input.Reloads == None) return;
    if (HandInventory.Input.Reloads.Secondary != None) HandInventory.Input.Reloads.Secondary.BeforeAnimation(W, Sequence);
    if (HandInventory.Input.Reloads.Audio != None) HandInventory.Input.Reloads.Audio.BeforeAnimation(W, Sequence);
    if (HandInventory.Input.Reloads.Pump != None) HandInventory.Input.Reloads.Pump.BeforeAnimation(W, Sequence);
    if (HandInventory.Input.Reloads.ManualAction != None) HandInventory.Input.Reloads.ManualAction.BeforeAnimation(W, Sequence);
}

  // Invoked at the actual stock callback, after any delayed engine frame.
simulated function int PhysicalReloadTimerGate(KFWeapon W, int Kind)
{
    if (HandInventory == None || HandInventory.Input == None || HandInventory.Input.Reloads == None) return 0;
    if (HandInventory.Input.Reloads.Secondary != None
        && HandInventory.Input.Reloads.Secondary.BeforeTimer(W, Kind) != 0) return 1;
    if (HandInventory.Input.Reloads.Brawlers != None
        && HandInventory.Input.Reloads.Brawlers.BeforeTimer(W, Kind) != 0) return 1;
    if (HandInventory.Input.Reloads.StepGate == None) return 0;
    return HandInventory.Input.Reloads.StepGate.BeforeTimer(W, Kind);
}

// The native adapter invokes the stock secondary state function directly,
// without entering that state or disturbing a concurrent primary reload.
simulated function bool NativePaySecondaryReload(KFWeapon W) { return false; }

simulated function bool NativeSecondaryReloadAllowed(KFWeapon W)
{
    return W != None && Human != None && W.Instigator == Human && W.Owner == Human
        && Human.IsLocallyControlled() && !W.IsInState('AltReloading')
        && HandInventory != None && HandInventory.Input != None
        && HandInventory.Input.Reloads != None && HandInventory.Input.Reloads.Secondary != None
        && HandInventory.Input.Reloads.Secondary.CanPay(W);
}

simulated function int NativeSecondaryReloadAmount(KFWeapon W)
{
    if (!NativeSecondaryReloadAllowed(W)) return 0;
    return Max(0, Min(W.MagazineCapacity[1] - W.AmmoCount[1],
        W.bInfiniteSpareAmmo ? W.MagazineCapacity[1] : W.SpareAmmoCount[1]));
}

simulated function bool ZedGrabAllowed()
{
    if (RootBridge != None) return RootBridge.ZedGrabAllowed();
    return class'VRExperimentalPolicy'.static.ZedGrabbingEnabled()
        && WorldInfo.NetMode == NM_Standalone && bZedGrabEnabled;
}

simulated function bool ExperimentalInteractionsEnabled()
{
    if (RootBridge != None) return RootBridge.ExperimentalInteractionsEnabled();
    return class'VRExperimentalPolicy'.static.InteractionsEnabled() && bExperimentalInteractions;
}

// Host side of arm loss (#210): the switch is on and this player's own stock
// gore allows mutilation (the row is hidden otherwise).
simulated function bool LivingArmLossEnabled()
{
    local KFGoreManager Gore;
    if (RootBridge != None) return RootBridge.LivingArmLossEnabled();
    if (!bExperimentalFeatures || !bLivingArmLoss) return false;
    Gore = KFGoreManager(WorldInfo.MyGoreEffectManager);
    return Gore != None && Gore.AllowMutilation();
}

// Experimental arm loss (#210): the native adapter calls this when stock
// KFPawn_Monster.HitZoneInjured runs here (an injury, or a Zed with a lost arm
// replicating in). Played next tick, once stock has applied the bit.
simulated function NativeArmLossInjured(KFPawn_Monster Zed)
{
    if (RootBridge != None) { RootBridge.NativeArmLossInjured(Zed); return; }
    if (Zed != None && PendingArmLoss.Find(Zed) == INDEX_NONE) PendingArmLoss.AddItem(Zed);
}

simulated function PlayPendingArmLoss()
{
    local int I;
    for (I = 0; I < PendingArmLoss.Length; ++I) class'VRLivingArmLoss'.static.PlayInjuredArms(PendingArmLoss[I]);
    PendingArmLoss.Length = 0;
}

simulated function bool UseLegacyMelee(bool bLegacy)
{
    return !ExperimentalInteractionsEnabled() || bLegacy;
}

simulated function bool MultiplayerGrabHostAllowed()
{
    return false;
}

simulated function bool RequestNetworkGrabDamage(Pawn Victim, float Amount, vector HitLocation, vector Momentum, name BoneName)
{
    if (RootBridge != None) return RootBridge.RequestNetworkGrabDamage(Victim, Amount, HitLocation, Momentum, BoneName);
    return false;
}

simulated function bool RequestNetworkGrabImpact(Actor Source, name Bone, Actor Target,
    vector Point, vector Direction, float Speed, float BaseDamage)
{
    if (RootBridge!=None) return RootBridge.RequestNetworkGrabImpact(Source,Bone,Target,Point,Direction,Speed,BaseDamage);
    return false;
}

simulated function bool IsLocalVRContext()
{
    return (WorldInfo.NetMode == NM_Standalone || WorldInfo.NetMode == NM_ListenServer)
        && PC != None && LocalPlayer(PC.Player) != None;
}

simulated function EnforceRenderSettings()
{
    // SCALE SET saves the current system-settings INI. Only the launcher with
    // isolated INI paths opts in; ordinary/manual configs default to False.
    if (!bApplyVRRenderSettings || NativeConnection != 1 || !IsLocalVRContext()
        || PC == None || LocalPlayer(PC.Player) == None) return;
    if (RenderSettings == None)
    {
        RenderSettings = new(self) class'VRRenderSettings';
        `log("KF2VR_RENDER_AB revision=1 settingsCache=" $ (!bDisableRenderSettingsCache));
    }
    RenderSettings.bDisableReadbackCache = bDisableRenderSettingsCache;
    RenderSettings.Update(PC, bVRPostProcessAA, bVRScreenEffects);
}

simulated function VRSessionUI MenuSession()
{
    local VRGameViewportClient VRViewport;
    if (RootBridge != None) return RootBridge.MenuSession();
    if (PC == None || LocalPlayer(PC.Player) == None) return None;
    VRViewport = VRGameViewportClient(LocalPlayer(PC.Player).ViewportClient);
    return VRViewport != None ? VRViewport.VRSession : None;
}

simulated function RefreshMenuState()
{
    local VRGameViewportClient VRViewport;
    if (PC != None && LocalPlayer(PC.Player) != None)
        VRViewport = VRGameViewportClient(LocalPlayer(PC.Player).ViewportClient);
    if (VRViewport != None && VRViewport.VRSession != None)
    {
        VRViewport.VRSession.AttachHands(self);
        VRViewport.VRSession.RefreshMenuState();
        NativeMenuContextValid = VRViewport.VRSession.NativeMenuContextValid;
        NativeMenuActive = VRViewport.VRSession.NativeMenuActive;
        NativeMenuTarget = VRViewport.VRSession.NativeMenuTarget;
        return;
    }
    NativeMenuContextValid = int(PC != None && IsLocalVRContext()
        && LocalPlayer(PC.Player) != None);
    NativeMenuActive = int(NativeMenuContextValid != 0 && PC.MyGFxManager != None
        && (PC.MyGFxManager.bMenusActive || PC.MyGFxManager.bMenusOpen || PC.MyGFxManager.CurrentPopup != None));
    NativeMenuTarget = None;
    if (NativeMenuActive != 0)
    {
        if (PC.MyGFxManager.CurrentPopup != None) NativeMenuTarget = PC.MyGFxManager.CurrentPopup;
        else NativeMenuTarget = PC.MyGFxManager.CurrentMenu;
    }
}

simulated function PrepareMenuInput()
{
    RefreshMenuState();
    if (NativeMenuActive == 0) return;
    if (PC.MyGFxManager.bUsingGamepad) PC.MyGFxManager.OnInputTypeChanged(false);
    // Native GFx input reads the adapter's scoped virtual viewport cursor.
    // SetMouse warps the OS cursor and cannot address our larger eye surface.
}

// Capsules keep a lunging player's head a full two radii from a Zed's centre
// -- about arm's length from its chest, and out of reach of one that rears
// back -- so fists and bashes could not land even with a real lunge. While a
// living Zed is against the capsule the view and hands may lean further, up
// to ZedLeanMetres. Walls come first: the widened lean is capped by the
// nearest world geometry in any direction around the eye, swept with a
// head-sized box, less LeanWallMargin, and it snaps back at once when a wall
// is the limit. Only the lean back after a Zed leaves is eased. None of this
// moves the pawn; it is presentation only.
simulated function UpdateLeanAllowance(float DeltaTime)
{
    local KFPawn_Monster M;
    local float Target, Gap, Limit;
    local vector Eye, HitLocation, HitNormal;
    local rotator Direction;
    local int I;
    Target = 0.05;
    if (Human != None && Human.Health > 0 && Human.Physics == PHYS_Walking && ZedLeanMetres > 0.05)
    {
        foreach WorldInfo.AllPawns(class'KFPawn_Monster', M, Human.Location, 250)
        {
            if (M.bDeleteMe || M.Health <= 0 || M.bPlayedDeath || M.GetTeamNum() == Human.GetTeamNum()) continue;
            Gap = VSize2D(M.Location - Human.Location) - Human.GetCollisionRadius() - M.GetCollisionRadius();
            if (Gap > ZedContactGap) continue;
            if (Abs(M.Location.Z - Human.Location.Z) > Human.GetCollisionHeight() + M.GetCollisionHeight()) continue;
            Target = ZedLeanMetres;
            break;
        }
    }
    // Widen at once; ease back only when the Zed goes, so the view is not
    // yanked out of a lunge.
    if (Target < NativeLeanAllowance) Target = FMax(Target, NativeLeanAllowance - DeltaTime * 0.8);
    // Walls always win, immediately, whenever the lean is above the default.
    if (Target > 0.05 && Human != None)
    {
        Eye = Human.Location + vect(0,0,1) * Human.BaseEyeHeight;
        Limit = Target * 100;
        for (I = 0; I < 16; ++I)
        {
            Direction.Yaw = I * 4096;
            if (Trace(HitLocation, HitNormal, Eye + vector(Direction) * (Target * 100 + LeanWallMargin),
                Eye, false, vect(10,10,10)) != None)
                Limit = FMin(Limit, VSize(HitLocation - Eye) - LeanWallMargin);
        }
        Target = FMax(0.05, FMin(Target, Limit / 100));
    }
    NativeLeanAllowance = Target;
}

simulated function RefreshEyeBase()
{
    NativeWristOffset = CurrentWristOffset();
    NativeFloorEyeHeight = (bSeatedPlay || Human == None) ? 0.0
        : (Human.default.CylinderComponent.CollisionHeight + Human.default.BaseEyeHeight) / 100.0;
    if (!(SeatedEyeOffset >= -40.0 && SeatedEyeOffset <= 12.0)) SeatedEyeOffset = 0.0;
    NativeSeatedEyeOffset = bSeatedPlay ? SeatedEyeOffset / 100.0 : 0.0;
    if (PC == None || PC.Pawn == None) return;
    NativeEyeBase = PC.Pawn == Human ? VREyeLocation() : PC.Pawn.GetPawnViewLocation();
}

// Right-hand aim frame, UU. Off with the Quest 2 profile: the raw grip origin.
simulated function vector CurrentWristOffset()
{
    local vector Offset;
    if (!bUseQuest2GripProfile) return vect(0,0,0);
    Offset = Quest2WristOffset + HandWristAdjust;
    // The adapter refuses anything past 20 UU; keep the nudge well inside it.
    if (VSize(Offset) > 16) Offset = Normal(Offset) * 16;
    return Offset;
}

// One frame of markers. Yellow: the OpenXR grip origin (palm centroid).
// Cyan: the wrist the game uses, with its aim axes (red forward, green up).
// Magenta: the drawn wrist bone. Touch the controllers together: the drawn
// hands should meet where the real ones do.
simulated function DrawAlignmentMarkers()
{
    local int H;
    local vector Wrist, Drawn, Palm, Forward, Up;
    local quat Q;
    local VRInteractiveReload Reloads;
    local VRChestGrenade Grenade;
    for (H = 0; H < 2; ++H)
    {
        if ((NativeValidMask & (1 << H)) == 0) continue;
        Wrist = H == 0 ? LeftPosition : RightPosition;
        Palm = PalmPosition(H);
        Drawn = RenderedHandPosition(H);
        Q = QuatFromRotator(H == 0 ? LeftRotation : RightRotation);
        Forward = QuatRotateVector(Q, vect(1,0,0));
        Up = QuatRotateVector(Q, vect(0,0,1));
        DrawDebugBox(Palm, vect(0.6,0.6,0.6), 255, 230, 0, false);
        DrawDebugBox(Wrist, vect(0.6,0.6,0.6), 0, 230, 255, false);
        DrawDebugLine(Palm, Wrist, 255, 255, 255, false);
        DrawDebugLine(Wrist, Wrist + Forward * 10, 255, 40, 40, false);
        DrawDebugLine(Wrist, Wrist + Up * 6, 40, 255, 40, false);
        DrawDebugBox(Drawn, vect(0.4,0.4,0.4), 255, 0, 255, false);
    }
    if (HandInventory == None || HandInventory.Input == None) return;
    Reloads = HandInventory.Input.Reloads;
    if (Reloads != None && Reloads.bActive && Reloads.Gun != None && Reloads.Gun.MySkelMesh != None)
    {
        // Green: where the ammunition must arrive; white: where it seats;
        // magenta: the ammunition the hand carries.
        DrawDebugBox(Reloads.AmmoTarget(), vect(0.8,0.8,0.8), 40, 255, 40, false);
        DrawDebugBox(Reloads.SeatLocation(), vect(0.5,0.5,0.5), 255, 255, 255, false);
        if (Reloads.HandMode == 1) DrawDebugBox(Reloads.HeldLocation(), vect(0.8,0.8,0.8), 255, 0, 255, false);
    }
    Grenade = HandInventory.Input.Grenade;
    if (Grenade != None)
    {
        // Orange: the grenade slot and its grab sphere around the palm.
        DrawDebugBox(Grenade.ChestGrabPosition(), vect(1,1,1), 255, 140, 0, false);
        DrawDebugSphere(Grenade.ChestGrabPosition(), Grenade.ChestGrabRadius(), 10, 255, 140, 0, false);
    }
}

// The palm centroid OpenXR reports as the grip origin: the published wrist
// minus the offset the adapter added. Reach zones (pouches, holsters, the
// grenade, the wallet) measure from here, because it is where the player's
// palm really is and it is the point they were all tuned against before the
// published hand position became the wrist.
simulated function vector PalmPosition(int Hand)
{
    local vector Offset;
    if (RootBridge != None) return RootBridge.PalmPosition(Hand);
    Offset = NativeWristOffset;
    if (Hand == 0)
    {
        Offset.Y = -Offset.Y;
        return LeftPosition - QuatRotateVector(QuatFromRotator(LeftRotation), Offset);
    }
    return RightPosition - QuatRotateVector(QuatFromRotator(RightRotation), Offset);
}

// Stock crouch still runs so every bIsCrouched bonus (spread, recoil, perk
// skills) and its replication stay stock; only the view's eye drop is undone.
// Lift is the gap to where a standing eye would be: zero at StartCrouch (which
// keeps world eye continuous), growing as EyeHeight eases to its crouched base.
simulated function vector VREyeLocation()
{
    local float Lift, MaxLift;
    if (Human == None) return vect(0,0,0);
    if (!bPhysicalCrouchEye && CrouchEyeLift <= 0) return Human.GetPawnViewLocation();
    MaxLift = Human.default.CylinderComponent.CollisionHeight - Human.CrouchHeight
        + Human.default.BaseEyeHeight - FMin(0.8 * Human.CrouchHeight, Human.CrouchHeight - 10);
    Lift = Human.default.CylinderComponent.CollisionHeight - Human.CylinderComponent.CollisionHeight
        + Human.default.BaseEyeHeight - Human.EyeHeight;
    // After exit, only decay: never pick up stair or landing dips as lift.
    Lift = FClamp(Lift, 0, (bPhysicalCrouchEye && Human.bIsCrouched) ? MaxLift : CrouchEyeLift);
    CrouchEyeLift = Lift > 0.1 ? Lift : 0.0;
    return Human.GetPawnViewLocation() + vect(0,0,1) * CrouchEyeLift;
}

// Body facing for every torso anchor, recomputed from the current head pose
// with no deadzone or catch-up, so a holster is always where it was the last
// time the player reached for it (docs/re/ARIZONA_SUNSHINE_2_RIG.md). The look
// direction decides it, which head roll cannot move. Past about 72 degrees of
// pitch that direction has almost no horizontal part, so the head's up axis,
// which points the way the body faces when looking down (and away from it
// when looking up), takes over until it alone decides at the vertical.
simulated function rotator BodyYaw()
{
    local vector X, Y, Z, Forward, Up;
    local float Horizontal;
    if (NativeHeadTracked != 0)
    {
        GetAxes(NativeHeadRotation, X, Y, Z);
        Forward = X; Forward.Z = 0;
        Up = Z; Up.Z = 0;
        if (X.Z > 0) Up = -Up;
        Horizontal = VSize(Forward);
        Forward += Up * FMax(0, 1 - Horizontal / 0.3);
        if (VSize(Forward) > 0.05)
        {
            BodyFrameYaw.Yaw = rotator(Forward).Yaw;
            bBodyFrameValid = true;
        }
    }
    if (!bBodyFrameValid) BodyFrameYaw.Yaw = PC != None ? PC.Rotation.Yaw : BodyRotation.Yaw;
    BodyFrameYaw.Pitch = 0; BodyFrameYaw.Roll = 0;
    return BodyFrameYaw;
}

// The neck, not the eyes: tipping the head to look down swings the eyes
// forward and down while the neck stays put, so anchors hung from here do not
// slide toward wherever the player looks.
// The belt ammo pouch on one hip, from the reload's belt offset in the torso
// frame. Physical reloads reach for it; the HUD pins the reserve count to it.
//
// Two modes. With a pistol in each hand (akimbo) each hand keeps its own hip
// pouch, as before; HOLSTER FIT can place each (POUCH_LEFT/RIGHT). Otherwise
// (unless bPerHandPouches) one shared pouch in front of the belly serves every gun:
// two guns' loads sit side by side in it, and a secondary load (VRBelt-
// ShellPresentation) stays beside its magazine. Offset keeps each caller's
// own displacement from the standard belt offset (the cylinder loader).
simulated function vector AmmoPouchPosition(int Hand, vector Offset)
{
    local vector PouchAt, Delta;
    local int Slot;
    Delta = Offset - class'VRInteractiveReload'.default.BeltOffset;
    if (Hand == 1) Delta.Y = -Delta.Y;
    if (bPerHandPouches || AkimboPouches())
    {
        Slot = Hand == 0 ? POUCH_LEFT : POUCH_RIGHT;
        if (!HolsterFitPlaced(Slot))
            return class'VRAmmoPouchAnchor'.static.Position(HeadPosition, NativeHeadRotation, BodyYaw(),
                Offset, AmmoPouchAdjustment, BodyNeckLength, Hand, NativeHeadTracked != 0);
        PouchAt = HolsterFitOffsets[Slot];
    }
    else
    {
        PouchAt = HolsterFitPlaced(POUCH_SHARED) ? HolsterFitOffsets[POUCH_SHARED] : SharedPouchDefault;
        // Two guns' loads sit side by side; one gun's sits where it was placed.
        if (TwoFirearmsHeld()) PouchAt.Y += Hand == 0 ? -SharedPouchSpread : SharedPouchSpread;
    }
    return BodyPivot() + ((PouchAt + Delta) >> BodyYaw());
}

// A one-handed firearm in each hand: the per-hand hip pouches.
simulated function bool AkimboPouches()
{
    if (!PouchHeldState()) return false;
    return bPouchAkimbo != 0;
}

simulated function bool TwoFirearmsHeld()
{
    if (!PouchHeldState()) return false;
    return bPouchTwoFirearms != 0;
}

// Both answers depend only on the two held items (profiles are fixed).
simulated function bool PouchHeldState()
{
    local VRWeaponRuntime Left, Right;
    local KFWeapon L, R;
    local int P;
    if (HandInventory == None || HandInventory.Registry == None) return false;
    Left = HandInventory.Registry.GetPrimary(0);
    Right = HandInventory.Registry.GetPrimary(1);
    if (Left == None || Right == None) return false;
    L = Left.Item; R = Right.Item;
    if (bPouchHeldKnown != 0 && L == PouchHeldLeft && R == PouchHeldRight) return true;
    PouchHeldLeft = L; PouchHeldRight = R; bPouchHeldKnown = 1;
    bPouchAkimbo = 0; bPouchTwoFirearms = 0;
    if (L == R) return true;
    if (OneHandedFirearm(L) && OneHandedFirearm(R)) bPouchAkimbo = 1;
    P = FindWeaponProfile(L);
    if (P < 0 || P >= WeaponProfiles.Length || !WeaponProfiles[P].bFirearm) return true;
    P = FindWeaponProfile(R);
    if (P >= 0 && P < WeaponProfiles.Length && WeaponProfiles[P].bFirearm) bPouchTwoFirearms = 1;
    return true;
}

simulated function bool OneHandedFirearm(KFWeapon W)
{
    local int P;
    P = FindWeaponProfile(W);
    return P >= 0 && P < WeaponProfiles.Length && WeaponProfiles[P].bFirearm && WeaponProfiles[P].bOneHanded;
}

simulated function int PouchMagazinePercent()
{
    return PouchMagazineSize > 0 ? Clamp(PouchMagazineSize, 50, 300) : DefaultPouchMagazineSize;
}

// The magazines' display scale and the matching grab reach.
simulated function float PouchMagazineScale() { return PouchMagazinePercent() / 100.0; }
simulated function float PouchReachScale() { return 1.0 + (PouchMagazineScale() - 1.0) * 0.5; }

// The current pouch's HOLSTER FIT size: the grab reach and the ammo shown.
simulated function float PouchSize(int Hand)
{
    if (bPerHandPouches || AkimboPouches()) return HolsterFitScale(Hand == 0 ? POUCH_LEFT : POUCH_RIGHT, 1.0);
    return HolsterFitScale(POUCH_SHARED, 1.0);
}

simulated function vector BodyPivot()
{
    local vector X, Y, Z;
    if (NativeHeadTracked == 0) return HeadPosition - vect(0,0,1) * BodyNeckLength;
    GetAxes(NativeHeadRotation, X, Y, Z);
    return HeadPosition - Z * BodyNeckLength;
}

// Holster I in the body frame. A legacy BodySlotOffsets entry was relative to
// head minus 42 UU; the level-head pivot is head minus BodyNeckLength.
simulated function vector BodyHolsterOffset(int I, vector Fallback)
{
    if (HolsterFitPlaced(I)) return HolsterFitOffsets[I];
    if (BodyHolsterOffsets.Length == 5 && I < 5) return BodyHolsterOffsets[I];
    if (BodySlotOffsets.Length == 5 && I < 5) return BodySlotOffsets[I] - vect(0,0,1) * (42 - BodyNeckLength);
    return Fallback;
}

simulated function bool HolsterFitPlaced(int I)
{
    return I >= 0 && I < HolsterFitOffsets.Length && HolsterFitOffsets[I] != vect(0,0,0);
}

simulated function int HolsterFitAnchor(int I)
{
    if (HolsterFitPlaced(I) && I < HolsterFitAnchors.Length) return HolsterFitAnchors[I];
    return 0;
}

simulated function float HolsterFitScale(int I, float Fallback)
{
    return (I >= 0 && I < HolsterFitScales.Length && HolsterFitScales[I] > 0) ? HolsterFitScales[I] : Fallback;
}

// Saves a hand-placed holster; bClear forgets it (back to the default).
simulated function SetHolsterFit(int I, vector Offset, rotator Rotation, int Anchor, float Scale, optional bool bClear)
{
    if (I < 0) return;
    if (HolsterFitOffsets.Length <= I) HolsterFitOffsets.Length = I + 1;
    if (HolsterFitRotations.Length <= I) HolsterFitRotations.Length = I + 1;
    if (HolsterFitAnchors.Length <= I) HolsterFitAnchors.Length = I + 1;
    if (HolsterFitScales.Length <= I) HolsterFitScales.Length = I + 1;
    HolsterFitOffsets[I] = bClear ? vect(0,0,0) : Offset;
    HolsterFitRotations[I] = bClear ? rot(0,0,0) : Rotation;
    if (bClear) Anchor = 0;
    HolsterFitAnchors[I] = Anchor;
    HolsterFitScales[I] = bClear ? 0.0 : Scale;
    SavePreferences();
}

// The other akimbo pouch, mirrored from Slot across the body's centre plane
// (body frame X forward, Y right, Z up): Y flips, and so do the rotation's
// yaw and roll, its turns about the axes that cross that plane.
simulated function MirrorAkimboPouch(int Slot)
{
    local vector Offset;
    local rotator R;
    if ((Slot != POUCH_LEFT && Slot != POUCH_RIGHT) || !HolsterFitPlaced(Slot) || HolsterFitAnchor(Slot) != 0) return;
    Offset = HolsterFitOffsets[Slot];
    Offset.Y = -Offset.Y;
    R = Slot < HolsterFitRotations.Length ? HolsterFitRotations[Slot] : rot(0,0,0);
    R.Yaw = -R.Yaw;
    R.Roll = -R.Roll;
    SetHolsterFit(POUCH_LEFT + POUCH_RIGHT - Slot, Offset, R, 0, HolsterFitScale(Slot, 1.0));
}

// Hover ring look per holster group; unset entries take the defaults.
simulated function int RingColor(int Group)
{
    Group = Clamp(Group, 0, RING_GROUPS - 1);
    if (Group < HolsterRingColors.Length && HolsterRingColors[Group] > 0) return HolsterRingColors[Group] - 1;
    return DefaultRingColor[Group];
}

simulated function int RingBrightness(int Group)
{
    Group = Clamp(Group, 0, RING_GROUPS - 1);
    if (Group < HolsterRingBrightness.Length && HolsterRingBrightness[Group] > 0) return HolsterRingBrightness[Group];
    return DefaultRingBrightness[Group];
}

simulated function int RingSize(int Group)
{
    Group = Clamp(Group, 0, RING_GROUPS - 1);
    if (Group < HolsterRingSizes.Length && HolsterRingSizes[Group] > 0) return HolsterRingSizes[Group];
    return DefaultRingSize[Group];
}

simulated function bool RingOn(int Group)
{
    Group = Clamp(Group, 0, RING_GROUPS - 1);
    if (Group < HolsterRingModes.Length && HolsterRingModes[Group] > 0) return HolsterRingModes[Group] == 1;
    return DefaultRingOn[Group] != 0;
}

simulated function SetRingOn(int Group, bool bOn)
{
    Group = Clamp(Group, 0, RING_GROUPS - 1);
    if (HolsterRingModes.Length <= Group) HolsterRingModes.Length = Group + 1;
    HolsterRingModes[Group] = bOn ? 1 : 2;
    SavePreferences();
}

// Stored +1 so a zero entry means "default".
simulated function SetRing(int Group, int Tint, int Brightness, int Size)
{
    Group = Clamp(Group, 0, RING_GROUPS - 1);
    if (HolsterRingColors.Length <= Group) HolsterRingColors.Length = Group + 1;
    if (HolsterRingBrightness.Length <= Group) HolsterRingBrightness.Length = Group + 1;
    if (HolsterRingSizes.Length <= Group) HolsterRingSizes.Length = Group + 1;
    HolsterRingColors[Group] = Tint + 1;
    HolsterRingBrightness[Group] = Brightness;
    HolsterRingSizes[Group] = Size;
    SavePreferences();
}

// The native tracking consumer supplies a bounded request before stock
// PlayerTick and consumes only this swept result. Keep this transaction
// separate from presentation for future saved-move prediction/server replay.
simulated function ApplyRoomMovement()
{
    local vector Before, Requested;
    RoomMoveAccepted = vect(0,0,0);
    if (!IsLocalVRContext() || PC == None || !PC.IsLocalController()
        || Human == None || PC.Pawn != Human || Human.Health <= 0
        || !PC.UsingFirstPersonCamera() || Human.Physics != PHYS_Walking
        || Human.IsDoingSpecialMove()) return;
    Requested = RoomMoveRequested;
    Requested.Z = 0;
    if (VSizeSq(Requested) > 225.01) return;
    if (DeferRoomMovement(Requested)) return;
    Before = Human.Location;
    Human.MoveSmooth(Requested);
    RoomMoveAccepted = Human.Location - Before;
}

// Standalone owns its own position and moves here and now. A network client
// must instead let the move pipeline apply this, at the same point the server
// will replay it, or the two sweep from different states and disagree on every
// move. Returning true means "taken; do not move the pawn here".
simulated function bool DeferRoomMovement(vector Requested)
{
    return false;
}

// The pinned compiler does not reliably emit config defaults from
// defaultproperties, and an old profile can carry zeroes from before these
// keys existed, so every value is recovered here the way VRSessionUI recovers
// its own. Range and recharge are deliberately NOT tied to SprintSpeed (460).
// Sprint parity -- the old 650 over 500 UU/s -- measured correctly and played
// badly: the arc costs real time to aim, so matching a runner's rate makes the
// hop feel like a penalty for using it. The current 1800 UU reach takes a
// deliberate 2.25 s on level ground, so it crosses a large room in one choice
// without becoming a rapid retreat chain. Tune this against how the room
// actually plays under pressure, not against what a sprinting player covers.
simulated function ValidateTeleportPreferences()
{
    if (bTeleportPreferencesValidated) return;
    bTeleportPreferencesValidated = true;
    if (LocomotionMode < 0 || LocomotionMode > 1) LocomotionMode = 0;
    // Shipped reach and recharge (see their declaration). The sustained speed
    // is also the authority rate (KF2VRNetPlayerController
    // TELEPORT_SERVER_SPEED), and the reach stays inside TELEPORT_LIMIT.
    TeleportRange = 1800;
    TeleportSustainedSpeed = 800;
    TeleportMinCooldown = 1;
    TeleportMaxCooldown = 2.50;
    // Validate vertical limits before deriving the longest possible hop.
    if (TeleportAscentLimit < 70 || TeleportAscentLimit > 1200) TeleportAscentLimit = 400;
    // MaxFallSpeed 1325 against gravity 1150 makes 763 the largest drop that
    // costs nothing on foot. Teleporting down is not worse than jumping down.
    if (TeleportDescentLimit < 100 || TeleportDescentLimit > 2000) TeleportDescentLimit = 700;
    // Full range over the sustained speed. Anything shorter quietly raises the
    // effective rate above the one number this is all tuned around. Use the
    // furthest legal 3-D spot because both client and authority bill VSize.
    if (TeleportMaxCooldown < FClamp(Sqrt(TeleportRange * TeleportRange
        + Square(FMax(TeleportAscentLimit, TeleportDescentLimit)))
        / FMax(TeleportSustainedSpeed, 1), TeleportMinCooldown, 4)
        || TeleportMaxCooldown > 4)
        TeleportMaxCooldown = FClamp(Sqrt(TeleportRange * TeleportRange
            + Square(FMax(TeleportAscentLimit, TeleportDescentLimit)))
            / FMax(TeleportSustainedSpeed, 1), TeleportMinCooldown, 4);
    if (TeleportNavRadius < 50 || TeleportNavRadius > 1000) TeleportNavRadius = 250;
    if (TeleportAimPitch != TeleportAimPitch || TeleportAimPitch < -30 || TeleportAimPitch > 45) TeleportAimPitch = 0;
    if (BlinkOutSeconds < 0 || BlinkOutSeconds > 0.5) BlinkOutSeconds = 0.08;
    if (BlinkInSeconds < 0 || BlinkInSeconds > 0.5) BlinkInSeconds = 0.12;
    if (BlinkScale < 0 || BlinkScale > 1) BlinkScale = 1.0;
}

// One relocation, one contract. Standalone moves the body here; a network
// client hands the request to its controller so the server decides, and the
// fade covers the round trip instead of a correction rubber-banding it.
simulated function bool RequestTeleport(vector Spot)
{
    if (DeferTeleport(Spot)) return true;
    ApplyTeleport(Spot);
    return false;
}

simulated function bool DeferTeleport(vector Spot)
{
    return false;
}

// Solo never defers, so nothing answers there; the network bridge's owner
// controller calls this when the server accepts or refuses.
simulated function TeleportAnswered(bool bAccepted)
{
    if (HandInventory == None || HandInventory.Input == None
        || HandInventory.Input.Teleport == None) return;
    HandInventory.Input.Teleport.ServerAnswered(bAccepted);
}

// The relocation contract: clear the exit,
// move, read the position back, and put the body where it was if it did not
// land. SetLocation returning true is not proof the actor is where it was
// asked to be, because stock overlap callbacks run inside it and can move it
// again. Collision is never disabled and no coordinate is written directly.
simulated function bool ApplyTeleport(vector Spot)
{
    local vector Before;
    if (Human == None || PC == None || PC.Pawn != Human || Human.Health <= 0
        || Human.Physics != PHYS_Walking || Human.IsDoingSpecialMove())
    {
        ++NativeTeleportRefused;
        return false;
    }
    Before = Human.Location;
    if (!Human.SetLocation(Spot) || VSizeSq(Human.Location - Spot) > 1.0)
    {
        if (VSizeSq(Human.Location - Before) > 0.01) Human.SetLocation(Before);
        ++NativeTeleportRefused;
        return false;
    }
    Human.Velocity = vect(0,0,0);
    Human.Acceleration = vect(0,0,0);
    // What the shipped AI teleport settles with. It re-establishes walking and
    // the correct base from the new spot rather than asserting a physics mode.
    Human.SetMovementPhysics();
    // A queued physical step was measured against the body that just moved.
    // The native seam rewrites this every tick in standalone, but clearing it
    // here keeps the rule in one place for both paths.
    RoomMoveRequested = vect(0,0,0);
    RoomMoveAccepted = vect(0,0,0);
    ++NativeTeleports;
    return true;
}

// Invoked only by the pinned native world-tick seam and its completion hook.
function PrepareInventoryFocus()
{
    NativeFocusScale = 1.0;
    if (InventoryFocus != None) InventoryFocus.PrepareNativeFrame();
}

function FinishInventoryFocus()
{
    if (InventoryFocus != None) InventoryFocus.FinishNativeFrame();
    NativeFocusScale = 1.0;
}

simulated event Tick(float DeltaTime)
{
    if (Training != None) Training.Update(DeltaTime);
    if (PendingArmLoss.Length > 0) PlayPendingArmLoss();
    if (!IsLocalVRContext() || PC == None || PC.Pawn == None)
    {
        ReleaseControls();
        if (InventoryFocus != None) InventoryFocus.Shutdown();
        if (HandInventory != None) { HandInventory.Shutdown(); HandInventory = None; }
        HandFillLight.SetEnabled(false);
        HideWeaponLaser();
        return;
    }
    if (PC.Pawn != Human)
    {
        ReleaseControls();
        if (InventoryFocus != None) InventoryFocus.Shutdown();
        if (HandInventory != None) { HandInventory.Shutdown(); HandInventory = None; }
        ArmsTree = None;
    }
    Human = KFPawn_Human(PC.Pawn);
    if (!class'VRWorldWeaponPolicy'.static.Enabled())
    {
        bWorldWeaponDrops = false;
        bAllowOtherWeaponPickup = false;
        bWorldDropRadialRecall = false;
    }
    if (!class'VRExperimentalPolicy'.static.InteractionsEnabled()) bExperimentalInteractions = false;
    if (!class'VRExperimentalPolicy'.static.StandingHoldsEnabled()) bExperimentalStandingHolds = false;
    // Shared launch defaults enable solo grabbing. A saved boolean is the
    // player's choice, including profiles predating the revision stamp.
    if (ZedGrabSettingsRevision < 1)
    {
        ZedGrabSettingsRevision = 1;
    }
    MigrateAmmoPreferences();
    UpdateLeanAllowance(DeltaTime);
    if (Human == None || Human.Health <= 0)
    {
        ReleaseControls();
        if (InventoryFocus != None) InventoryFocus.Shutdown();
        if (HandInventory != None) { HandInventory.Shutdown(); HandInventory = None; }
        HandFillLight.SetEnabled(false); HideWeaponLaser(); return;
    }
    // Intercepted before its script body, also used to register this instance.
    NativeHandsUpdate();
    NativeWorldDropUpdate();
    if (RootBridge == None) ReconcileCycleEjections();
    // Native session panels do not set the stock GFx menu flags. Refresh their
    // state before either hand can read a trigger or reload button this tick.
    RefreshMenuState();
    if ((NativeMenuActive != 0) != (NativeMenuInputBlocked != 0)) ReleaseControls();
    NativeMenuInputBlocked = int(NativeMenuActive != 0);
    UpdateSeekerLockOn();
    UpdateRiotShield();
    if (RootBridge == None) UpdatePerkGrips();
    if (RootBridge == None)
    {
        if (HitHaptics == None) HitHaptics = new(self) class'VRHitHaptics';
        HitHaptics.Update(self);
    }
    HandFillLight.SetEnabled(NativeValidMask != 0);
    if (!bNativeEnabled)
    {
        ReleaseControls(); if (InventoryFocus != None) InventoryFocus.Shutdown(); HideWeaponLaser();
        // The charge glow is only refreshed by the inventory update skipped here.
        if (HandInventory != None && HandInventory.FistCharge != None) HandInventory.FistCharge.CancelAll("disabled");
        return;
    }
    ApplyLocalBindings();
    if (InventoryFocus == None)
    {
        InventoryFocus = new(self) class'VRInventoryFocus';
        InventoryFocus.Initialize(self);
    }
    if (InventoryFocus != None)
    {
        InventoryFocus.Update(DeltaTime);
    }
    if (FreeHandPose == None) FreeHandPose = new(self) class'VRFreeHandPose';
    FreeHandPose.Advance(self, DeltaTime);
    InitializeFreeHands();
    if (bIndependentHands)
    {
        if (HandInventory != None && HandInventory.bShuttingDown) HandInventory = None;
        if (HandInventory == None)
        {
            ConfigureWeapon(None);
            HandInventory = new(self) class'VRHandInventory';
            if (!HandInventory.Initialize(self)) HandInventory = None;
        }
        if (HandInventory != None)
        {
            HandInventory.Update(DeltaTime);
            if (bAlignmentMarkers) DrawAlignmentMarkers();
        }
    }
    else
    {
        UpdateHands();
        if (PhysicalMelee != None) PhysicalMelee.Update();
        if (PhysicalBash != None) PhysicalBash.Update();
    }
    // Resource/movie creation stays on Tick; the native late-placement hook
    // may only update a previously created HUD.
    if (SpatialHUD == None && !bSpatialHUDInitFailed && NativeConnection > 0 && (NativeValidMask & 3) != 0)
    {
        SpatialHUD = Spawn(class'VRSpatialHUD', self);
        if (SpatialHUD == None || !SpatialHUD.InitializeHUD(self))
        {
            bSpatialHUDInitFailed = true;
            if (SpatialHUD != None) SpatialHUD.Destroy();
            SpatialHUD = None;
            `log("KF2VR_HUD unavailable: stock HUD preserved");
        }
    }
    UpdateSpatialHUD();
}

simulated function NativeWorldDropUpdate() { NativeWorldDropVersion = 0; }

// Solo spawns VRHandsBridge and Host/Join spawns the network subclass, so
// each has its own config section. Every save writes both sections and both
// in-memory defaults, so a choice made in one mode is the same in the other.
static function class<VRHandsBridge> SiblingPreferenceClass(class<VRHandsBridge> C)
{
    if (C != class'VRHandsBridge') return class'VRHandsBridge';
    return class<VRHandsBridge>(DynamicLoadObject("KF2VRNetClient.KF2VRNetHandsBridge", class'Class', true));
}

simulated function CopyPreferencesTo(class<VRHandsBridge> To)
{
    To.default.ActiveControllerFitProfile = ActiveControllerFitProfile;
    To.default.HapticStrength = HapticStrength; To.default.GrenadeZoneScale = GrenadeZoneScale;
    To.default.AmmoPouchScale = AmmoPouchScale; To.default.bUseQuest2GripProfile = bUseQuest2GripProfile;
    To.default.bSeatedPlay = bSeatedPlay; To.default.SeatedEyeOffset = SeatedEyeOffset;
    To.default.bStickCrouch = bStickCrouch; To.default.FirearmAimPitchDegrees = FirearmAimPitchDegrees;
    To.default.FirearmAimYawDegrees = FirearmAimYawDegrees;
    To.default.FirearmAimRollDegrees = FirearmAimRollDegrees; To.default.HandWristAdjust = HandWristAdjust;
    To.default.SpatialMenuDistance = SpatialMenuDistance; To.default.SpatialMenuHeight = SpatialMenuHeight;
    To.default.SpatialMenuScale = SpatialMenuScale; To.default.TopHudFollowMode = TopHudFollowMode;
    To.default.TopHudDistance = TopHudDistance; To.default.TopHudHeight = TopHudHeight;
    To.default.TopHudScale = TopHudScale; To.default.TopHudYawDeadZoneDegrees = TopHudYawDeadZoneDegrees;
    To.default.TopHudPitchDeadZoneDegrees = TopHudPitchDeadZoneDegrees;
    To.default.TopHudTranslationDeadZone = TopHudTranslationDeadZone;
    To.default.TopHudDetailLookDegrees = TopHudDetailLookDegrees;
    To.default.bWeaponAmmoReadouts = bWeaponAmmoReadouts; To.default.bDamagePopups = bDamagePopups;
    To.default.bPerformanceScopes = bPerformanceScopes;
    To.default.WeaponAmmoReadoutScale = WeaponAmmoReadoutScale;
    To.default.WeaponAmmoReadoutForward = WeaponAmmoReadoutForward;
    To.default.WeaponAmmoReadoutHeight = WeaponAmmoReadoutHeight; To.default.bWristwatchHUD = bWristwatchHUD;
    To.default.WristwatchOffset = WristwatchOffset; To.default.WristwatchRotation = WristwatchRotation;
    To.default.WristwatchScale = WristwatchScale; To.default.ChestGrenadeOffset = ChestGrenadeOffset;
    To.default.bChestGrenadeCentered = bChestGrenadeCentered;
    To.default.bApplyVRRenderSettings = bApplyVRRenderSettings;
    To.default.bDisableRenderSettingsCache = bDisableRenderSettingsCache;
    To.default.bVRPostProcessAA = bVRPostProcessAA; To.default.bVRScreenEffects = bVRScreenEffects;
    To.default.bWeaponLasers = bWeaponLasers; To.default.bIndependentHands = bIndependentHands;
    To.default.bToggleGrip = bToggleGrip; To.default.bHoldSupportGrip = bHoldSupportGrip;
    To.default.bSupportHandCarry = bSupportHandCarry; To.default.bBodySlotsEnabled = bBodySlotsEnabled;
    To.default.bDisableSupportHandAim = bDisableSupportHandAim; To.default.bZedGrabEnabled = bZedGrabEnabled;
    To.default.bLauncherTriggerOnly = bLauncherTriggerOnly;
    To.default.ZedGrabSettingsRevision = ZedGrabSettingsRevision;
    To.default.bExperimentalInteractions = bExperimentalInteractions;
    To.default.bExperimentalFeatures = bExperimentalFeatures; To.default.bLivingArmLoss = bLivingArmLoss;
    To.default.bMeleeHitStop = bMeleeHitStop; To.default.bLegacyMeleeHaptics = bLegacyMeleeHaptics;
    To.default.bMeleeDebugDraw = bMeleeDebugDraw;
    To.default.bLegacyMeleeDamageCurve = bLegacyMeleeDamageCurve;
    To.default.bLegacyMeleeEdge = bLegacyMeleeEdge;
    To.default.bLegacyMeleeCorpseTouch = bLegacyMeleeCorpseTouch;
    To.default.bLegacyMeleeWeight = bLegacyMeleeWeight;
    To.default.bLegacyMeleeHitReaction = bLegacyMeleeHitReaction;
    To.default.bLegacyMeleeParry = bLegacyMeleeParry;
    To.default.bLegacyMeleeDismemberGate = bLegacyMeleeDismemberGate;
    To.default.bLegacyMeleePalmShove = bLegacyMeleePalmShove;
    To.default.bPerHandPouches = bPerHandPouches; To.default.HolsterRingColors = HolsterRingColors;
    To.default.bSeparateAkimboPouches = bSeparateAkimboPouches;
    To.default.HolsterRingBrightness = HolsterRingBrightness; To.default.HolsterRingSizes = HolsterRingSizes;
    To.default.HolsterRingModes = HolsterRingModes; To.default.KnifeTiltDegrees = KnifeTiltDegrees;
    To.default.PouchMagazineSize = PouchMagazineSize;
    To.default.bNoSharedWheel = bNoSharedWheel;
    To.default.bLegacyMeleeImpactReaction = bLegacyMeleeImpactReaction;
    To.default.bLegacyMeleePommel = bLegacyMeleePommel;
    To.default.bLegacyMeleeWallStop = bLegacyMeleeWallStop;
    To.default.bLegacyMeleeSlidingGrip = bLegacyMeleeSlidingGrip;
    To.default.bLegacyMeleeGrabEscape = bLegacyMeleeGrabEscape;
    To.default.bLegacyMeleeStab = bLegacyMeleeStab;
    To.default.bLegacyMeleeGrapplePose = bLegacyMeleeGrapplePose;
    To.default.bLegacyMeleeRegionGrab = bLegacyMeleeRegionGrab;
    To.default.bExperimentalStandingHolds = bExperimentalStandingHolds;
    To.default.bLegacyMeleePalmSeat = bLegacyMeleePalmSeat;
    To.default.bLegacyMeleeGhostHand = bLegacyMeleeGhostHand;
    To.default.bLegacyMeleeRubbing = bLegacyMeleeRubbing; To.default.bLegacyMeleeArmPin = bLegacyMeleeArmPin;
    To.default.bBoxingGloves = bBoxingGloves; To.default.bSuperStrength = bSuperStrength;
    To.default.bInteractiveReloads = bInteractiveReloads; To.default.bReloadHints = bReloadHints;
    To.default.bAllowFullMagazineEject = bAllowFullMagazineEject; To.default.bRealisticAmmo = bRealisticAmmo;
    To.default.bGrabReleasesMagazine = bGrabReleasesMagazine;
    To.default.MagazineReleaseSettingsRevision = MagazineReleaseSettingsRevision;
    To.default.ReloadStyleAlignmentRevision = ReloadStyleAlignmentRevision;
    To.default.AmmoRuleSettingsRevision = AmmoRuleSettingsRevision; To.default.ReloadPreset = ReloadPreset;
    To.default.bKeepChamberedRound = bKeepChamberedRound; To.default.bLoseReloadAmmo = bLoseReloadAmmo;
    To.default.bRecoverMagazineAmmo = bRecoverMagazineAmmo;
    To.default.bFreeWeaponCycling = bFreeWeaponCycling; To.default.bWorldWeaponDrops = bWorldWeaponDrops;
    To.default.bAllowOtherWeaponPickup = bAllowOtherWeaponPickup;
    To.default.bWorldDropRadialRecall = bWorldDropRadialRecall;
    To.default.bDisableGravityPull = bDisableGravityPull;
    To.default.WorldDropReturnPolicy = WorldDropReturnPolicy;
    To.default.WorldDropReturnSeconds = WorldDropReturnSeconds;
    To.default.bPerkReloadMagnet = bPerkReloadMagnet; To.default.bReloadStopsSprint = bReloadStopsSprint;
    To.default.bEmptyTriggerReloads = bEmptyTriggerReloads;
    To.default.bUnlockDeferredReloads = bUnlockDeferredReloads;
    To.default.bSightLineConvergence = bSightLineConvergence; To.default.bSightPointAim = bSightPointAim;
    To.default.BodySlotOffsets = BodySlotOffsets; To.default.BodyHolsterOffsets = BodyHolsterOffsets;
    To.default.HolsterFitOffsets = HolsterFitOffsets; To.default.HolsterFitRotations = HolsterFitRotations;
    To.default.HolsterFitAnchors = HolsterFitAnchors; To.default.HolsterFitScales = HolsterFitScales;
    To.default.bHolsterRestoreGun = bHolsterRestoreGun;
    To.default.bPickedPistolsTakeHolsters = bPickedPistolsTakeHolsters;
    To.default.AmmoPouchAdjustment = AmmoPouchAdjustment; To.default.SelectorFavorites = SelectorFavorites;
    To.default.bControllerRelativeMovement = bControllerRelativeMovement;
    To.default.MovementHand = MovementHand; To.default.PreferredWeaponHand = PreferredWeaponHand;
    To.default.LocomotionMode = LocomotionMode; To.default.TeleportAscentLimit = TeleportAscentLimit;
    To.default.TeleportDescentLimit = TeleportDescentLimit; To.default.TeleportNavRadius = TeleportNavRadius;
    To.default.bTeleportArrivalFacing = bTeleportArrivalFacing;
    To.default.TeleportAimPitch = TeleportAimPitch; To.default.BlinkOutSeconds = BlinkOutSeconds;
    To.default.BlinkInSeconds = BlinkInSeconds; To.default.BlinkScale = BlinkScale;
}

static function CopyDefaultPreferencesTo(class<VRHandsBridge> To)
{
    To.default.ActiveControllerFitProfile = default.ActiveControllerFitProfile;
    To.default.HapticStrength = default.HapticStrength;
    To.default.GrenadeZoneScale = default.GrenadeZoneScale;
    To.default.AmmoPouchScale = default.AmmoPouchScale;
    To.default.bUseQuest2GripProfile = default.bUseQuest2GripProfile;
    To.default.bSeatedPlay = default.bSeatedPlay; To.default.SeatedEyeOffset = default.SeatedEyeOffset;
    To.default.bStickCrouch = default.bStickCrouch;
    To.default.FirearmAimPitchDegrees = default.FirearmAimPitchDegrees;
    To.default.FirearmAimYawDegrees = default.FirearmAimYawDegrees;
    To.default.FirearmAimRollDegrees = default.FirearmAimRollDegrees;
    To.default.HandWristAdjust = default.HandWristAdjust;
    To.default.SpatialMenuDistance = default.SpatialMenuDistance;
    To.default.SpatialMenuHeight = default.SpatialMenuHeight;
    To.default.SpatialMenuScale = default.SpatialMenuScale;
    To.default.TopHudFollowMode = default.TopHudFollowMode;
    To.default.TopHudDistance = default.TopHudDistance; To.default.TopHudHeight = default.TopHudHeight;
    To.default.TopHudScale = default.TopHudScale;
    To.default.TopHudYawDeadZoneDegrees = default.TopHudYawDeadZoneDegrees;
    To.default.TopHudPitchDeadZoneDegrees = default.TopHudPitchDeadZoneDegrees;
    To.default.TopHudTranslationDeadZone = default.TopHudTranslationDeadZone;
    To.default.TopHudDetailLookDegrees = default.TopHudDetailLookDegrees;
    To.default.bWeaponAmmoReadouts = default.bWeaponAmmoReadouts;
    To.default.bDamagePopups = default.bDamagePopups;
    To.default.bPerformanceScopes = default.bPerformanceScopes;
    To.default.WeaponAmmoReadoutScale = default.WeaponAmmoReadoutScale;
    To.default.WeaponAmmoReadoutForward = default.WeaponAmmoReadoutForward;
    To.default.WeaponAmmoReadoutHeight = default.WeaponAmmoReadoutHeight;
    To.default.bWristwatchHUD = default.bWristwatchHUD;
    To.default.WristwatchOffset = default.WristwatchOffset;
    To.default.WristwatchRotation = default.WristwatchRotation;
    To.default.WristwatchScale = default.WristwatchScale;
    To.default.ChestGrenadeOffset = default.ChestGrenadeOffset;
    To.default.bChestGrenadeCentered = default.bChestGrenadeCentered;
    To.default.bApplyVRRenderSettings = default.bApplyVRRenderSettings;
    To.default.bDisableRenderSettingsCache = default.bDisableRenderSettingsCache;
    To.default.bVRPostProcessAA = default.bVRPostProcessAA;
    To.default.bVRScreenEffects = default.bVRScreenEffects; To.default.bWeaponLasers = default.bWeaponLasers;
    To.default.bIndependentHands = default.bIndependentHands; To.default.bToggleGrip = default.bToggleGrip;
    To.default.bHoldSupportGrip = default.bHoldSupportGrip;
    To.default.bSupportHandCarry = default.bSupportHandCarry;
    To.default.bBodySlotsEnabled = default.bBodySlotsEnabled;
    To.default.bDisableSupportHandAim = default.bDisableSupportHandAim;
    To.default.bLauncherTriggerOnly = default.bLauncherTriggerOnly;
    To.default.bZedGrabEnabled = default.bZedGrabEnabled;
    To.default.ZedGrabSettingsRevision = default.ZedGrabSettingsRevision;
    To.default.bExperimentalInteractions = default.bExperimentalInteractions;
    To.default.bExperimentalFeatures = default.bExperimentalFeatures; To.default.bLivingArmLoss = default.bLivingArmLoss;
    To.default.bMeleeHitStop = default.bMeleeHitStop;
    To.default.bMeleeDebugDraw = default.bMeleeDebugDraw;
    To.default.bLegacyMeleeHaptics = default.bLegacyMeleeHaptics;
    To.default.bLegacyMeleeDamageCurve = default.bLegacyMeleeDamageCurve;
    To.default.bLegacyMeleeEdge = default.bLegacyMeleeEdge;
    To.default.bLegacyMeleeCorpseTouch = default.bLegacyMeleeCorpseTouch;
    To.default.bLegacyMeleeWeight = default.bLegacyMeleeWeight;
    To.default.bLegacyMeleeHitReaction = default.bLegacyMeleeHitReaction;
    To.default.bLegacyMeleeParry = default.bLegacyMeleeParry;
    To.default.bLegacyMeleeDismemberGate = default.bLegacyMeleeDismemberGate;
    To.default.bLegacyMeleePalmShove = default.bLegacyMeleePalmShove;
    To.default.bLegacyMeleeImpactReaction = default.bLegacyMeleeImpactReaction;
    To.default.bLegacyMeleePommel = default.bLegacyMeleePommel;
    To.default.bLegacyMeleeWallStop = default.bLegacyMeleeWallStop;
    To.default.bLegacyMeleeSlidingGrip = default.bLegacyMeleeSlidingGrip;
    To.default.bLegacyMeleeGrabEscape = default.bLegacyMeleeGrabEscape;
    To.default.bLegacyMeleeStab = default.bLegacyMeleeStab;
    To.default.bLegacyMeleeGrapplePose = default.bLegacyMeleeGrapplePose;
    To.default.bLegacyMeleeRegionGrab = default.bLegacyMeleeRegionGrab;
    To.default.bExperimentalStandingHolds = default.bExperimentalStandingHolds;
    To.default.bLegacyMeleePalmSeat = default.bLegacyMeleePalmSeat;
    To.default.bLegacyMeleeGhostHand = default.bLegacyMeleeGhostHand;
    To.default.bLegacyMeleeRubbing = default.bLegacyMeleeRubbing;
    To.default.bLegacyMeleeArmPin = default.bLegacyMeleeArmPin;
    To.default.bBoxingGloves = default.bBoxingGloves; To.default.bSuperStrength = default.bSuperStrength;
    To.default.bInteractiveReloads = default.bInteractiveReloads;
    To.default.bReloadHints = default.bReloadHints;
    To.default.bAllowFullMagazineEject = default.bAllowFullMagazineEject;
    To.default.bGrabReleasesMagazine = default.bGrabReleasesMagazine;
    To.default.MagazineReleaseSettingsRevision = default.MagazineReleaseSettingsRevision;
    To.default.ReloadStyleAlignmentRevision = default.ReloadStyleAlignmentRevision;
    To.default.bRealisticAmmo = default.bRealisticAmmo;
    To.default.AmmoRuleSettingsRevision = default.AmmoRuleSettingsRevision;
    To.default.ReloadPreset = default.ReloadPreset;
    To.default.bKeepChamberedRound = default.bKeepChamberedRound;
    To.default.bLoseReloadAmmo = default.bLoseReloadAmmo;
    To.default.bRecoverMagazineAmmo = default.bRecoverMagazineAmmo;
    To.default.bFreeWeaponCycling = default.bFreeWeaponCycling;
    To.default.bWorldWeaponDrops = default.bWorldWeaponDrops;
    To.default.bAllowOtherWeaponPickup = default.bAllowOtherWeaponPickup;
    To.default.bWorldDropRadialRecall = default.bWorldDropRadialRecall;
    To.default.bDisableGravityPull = default.bDisableGravityPull;
    To.default.WorldDropReturnPolicy = default.WorldDropReturnPolicy;
    To.default.WorldDropReturnSeconds = default.WorldDropReturnSeconds;
    To.default.bPerkReloadMagnet = default.bPerkReloadMagnet;
    To.default.bReloadStopsSprint = default.bReloadStopsSprint;
    To.default.bEmptyTriggerReloads = default.bEmptyTriggerReloads;
    To.default.bUnlockDeferredReloads = default.bUnlockDeferredReloads;
    To.default.bSightLineConvergence = default.bSightLineConvergence;
    To.default.bSightPointAim = default.bSightPointAim; To.default.BodySlotOffsets = default.BodySlotOffsets;
    To.default.BodyHolsterOffsets = default.BodyHolsterOffsets;
    To.default.HolsterFitOffsets = default.HolsterFitOffsets;
    To.default.HolsterFitRotations = default.HolsterFitRotations;
    To.default.HolsterFitAnchors = default.HolsterFitAnchors;
    To.default.HolsterFitScales = default.HolsterFitScales;
    To.default.bHolsterRestoreGun = default.bHolsterRestoreGun;
    To.default.bPickedPistolsTakeHolsters = default.bPickedPistolsTakeHolsters;
    To.default.bPerHandPouches = default.bPerHandPouches; To.default.HolsterRingColors = default.HolsterRingColors;
    To.default.bSeparateAkimboPouches = default.bSeparateAkimboPouches;
    To.default.HolsterRingBrightness = default.HolsterRingBrightness; To.default.HolsterRingSizes = default.HolsterRingSizes;
    To.default.HolsterRingModes = default.HolsterRingModes; To.default.KnifeTiltDegrees = default.KnifeTiltDegrees;
    To.default.PouchMagazineSize = default.PouchMagazineSize;
    To.default.bNoSharedWheel = default.bNoSharedWheel;
    To.default.AmmoPouchAdjustment = default.AmmoPouchAdjustment;
    To.default.SelectorFavorites = default.SelectorFavorites;
    To.default.bControllerRelativeMovement = default.bControllerRelativeMovement;
    To.default.MovementHand = default.MovementHand;
    To.default.PreferredWeaponHand = default.PreferredWeaponHand;
    To.default.LocomotionMode = default.LocomotionMode;
    To.default.TeleportAscentLimit = default.TeleportAscentLimit;
    To.default.TeleportDescentLimit = default.TeleportDescentLimit;
    To.default.TeleportNavRadius = default.TeleportNavRadius;
    To.default.bTeleportArrivalFacing = default.bTeleportArrivalFacing;
    To.default.TeleportAimPitch = default.TeleportAimPitch;
    To.default.BlinkOutSeconds = default.BlinkOutSeconds; To.default.BlinkInSeconds = default.BlinkInSeconds;
    To.default.BlinkScale = default.BlinkScale;
}

simulated function SavePreferences()
{
    local class<VRHandsBridge> Sibling;
    // Training's temporary hint override never reaches the saved profile.
    if (Training != None) Training.SuspendOverrides();
    SaveConfig();
    CopyPreferencesTo(Class);
    Sibling = SiblingPreferenceClass(Class);
    if (Sibling != None)
    {
        CopyPreferencesTo(Sibling);
        Sibling.static.StaticSaveConfig();
    }
    if (Training != None) Training.ResumeOverrides();
}

simulated function bool TrainingActive()
{
    return Training != None && Training.bActive;
}

simulated function StartTraining()
{
    if (Training == None)
    {
        Training = new(self) class'VRTraining';
        Training.Bridge = self;
    }
    Training.Start();
}

static function SaveDefaultPreferences()
{
    local class<VRHandsBridge> Sibling;
    StaticSaveConfig();
    Sibling = SiblingPreferenceClass(default.Class);
    if (Sibling == None) return;
    CopyDefaultPreferencesTo(Sibling);
    Sibling.static.StaticSaveConfig();
}

static function MigrateAmmoDefaults()
{
    if (default.AmmoRuleSettingsRevision >= 1) return;
    default.bKeepChamberedRound = default.bRealisticAmmo;
    default.bLoseReloadAmmo = default.bRealisticAmmo;
    default.bRecoverMagazineAmmo = default.bRealisticAmmo;
    default.AmmoRuleSettingsRevision = 1;
    SaveDefaultPreferences();
}

simulated function MigrateAmmoPreferences()
{
    if (AmmoRuleSettingsRevision >= 1) return;
    bKeepChamberedRound = bRealisticAmmo;
    bLoseReloadAmmo = bRealisticAmmo;
    bRecoverMagazineAmmo = bRealisticAmmo;
    AmmoRuleSettingsRevision = 1;
    SavePreferences();
}

simulated function int NativeAllocateWeaponActionSerial() { return 0; }

simulated function int AllocateWeaponActionSerial()
{
    if (RootBridge != None) return RootBridge.AllocateWeaponActionSerial();
    return NativeWorldDropVersion == 9 ? NativeAllocateWeaponActionSerial() : 0;
}

simulated function int SendCycleEject(KFWeapon W, int Hand, int Count)
{
    local int Serial;
    local VRWeaponRuntime R;
    if (WorldInfo.NetMode == NM_Client || NativeWorldDropVersion != 9
        || W == None || W.Instigator != Human || W.Owner != Human || W.InvManager != Human.InvManager) return 0;
    if (HeldInventory == None) return 0;
    R = HeldInventory.FindItem(W);
    if (R == None) return 0;
    Serial = AllocateWeaponActionSerial();
    if (Serial <= 0 || !class'VRWeaponActionBarrier'.static.Eject(W, W.AmmoCount[0], Count)) return 0;
    R.CycleResultAmmo = W.AmmoCount[0]; R.CycleResultReserve = W.SpareAmmoCount[0];
    return Serial;
}

simulated function int PouchDosh(KFWeapon W)
{
    local KFWeap_AssaultRifle_Doshinegun D;
    if (RootBridge != None) return RootBridge.PouchDosh(W);
    D = KFWeap_AssaultRifle_Doshinegun(W);
    return (D != None && D.KFPRI != None) ? Max(int(D.KFPRI.Score), 0) : 0;
}

simulated function int PouchReserve(KFWeapon W, optional byte Slot)
{
    if (Slot == 0 && KFWeap_AssaultRifle_Doshinegun(W) != None)
        return PouchDosh(W) / Max(KFWeap_AssaultRifle_Doshinegun(W).DoshCost, 1);
    return class'VRPouchAmmo'.static.Reserve(W, Slot);
}

simulated function bool DiscardPouchAmmo(KFWeapon W, int Count, optional byte Slot,
    optional vector At, optional rotator Facing, optional vector Velocity, optional float Scale=1)
{
    if (RootBridge != None) return RootBridge.DiscardPouchAmmo(W, Count, Slot, At, Facing, Velocity, Scale);
    if (WorldInfo.NetMode == NM_Client || Human == None || W == None || W.Owner != Human || W.Instigator != Human
        || W.InvManager != Human.InvManager || Count <= 0 || Count > class'VRPouchAmmo'.static.Limit(W, Slot))
    return false;
    if (class'VRPouchAmmo'.static.Recoverable(W, Slot) && !PrepareMagazineAuthority())
    return false;
    if (class'VRPouchAmmo'.static.Release(self, Human, W, Count, Slot, AllocateWeaponActionSerial(), At, Facing, Velocity, Scale) > 0) return true;
    return false;
}

simulated function bool PouchAmmoPending()
{
    return RootBridge != None && RootBridge.PouchAmmoPending();
}

simulated function int PendingPouchRounds(KFWeapon W, optional byte Slot)
{
    return RootBridge != None ? RootBridge.PendingPouchRounds(W, Slot) : 0;
}

simulated function byte ReadCycleEject(KFWeapon W, int Serial, out int Ammo, out int Reserve)
{
    local VRWeaponRuntime R;
    Ammo = -1; Reserve = 0;
    if (HeldInventory != None) R = HeldInventory.FindItem(W);
    if (R == None || Serial != R.CycleEjectRequest) return 3;
    Ammo = R.CycleResultAmmo; Reserve = R.CycleResultReserve;
    return 1;
}

simulated function bool BeginCycleEject(VRWeaponRuntime R, int Hand, int Count)
{
    local int Token;
    if (RootBridge != None) return RootBridge.BeginCycleEject(R, Hand, Count);
    if (R == None || !R.IsCurrent() || R.MechanismPending != 0 || Hand < 0 || Hand > 1
        || (R.PrimaryHand != Hand && R.SupportHand != Hand) || NativeWorldDropVersion != 9
        || Count <= 0 || Count != Min(R.Item.AmmoCount[0], class'VRWeaponActionBarrier'.static.LiveRoundCount(R.Item))) return false;
    Token = SendCycleEject(R.Item, Hand, Count);
    if (Token <= 0) return false;
    R.CycleEjectRequest = Token; R.CycleEjectCount = Count; R.MechanismPending = 1;
    return true;
}

simulated function AcknowledgeCycleEject(int Serial) {}
simulated function AbandonCycleEject(int Serial) {}

simulated function ReconcileCycleEjections()
{
    local int I, Ammo, Reserve;
    local byte Status;
    local VRWeaponRuntime R;
    local VRInteractiveReload Reloads;
    local bool bSuperseded;
    if (HeldInventory == None) return;
    if (HandInventory != None && HandInventory.Input != None) Reloads = HandInventory.Input.Reloads;
    for (I = 0; I < HeldInventory.Items.Length; ++I)
    {
        R = HeldInventory.Items[I];
        if (R == None || R.CycleEjectRequest <= 0) continue;
        Status = ReadCycleEject(R.Item, R.CycleEjectRequest, Ammo, Reserve);
        // Receipt serials only rise. Wait while ours is still ahead; a later
        // marker on this gun means its stock corrections (including ours)
        // already landed, so this reply's counts are stale but it is settled.
        if (Status == 0 || (Status != 3 && WorldInfo.NetMode == NM_Client
            && R.IsCurrent() && R.WeaponReceiptSerial < R.CycleEjectRequest)) continue;
        bSuperseded = WorldInfo.NetMode == NM_Client && R.IsCurrent() && R.WeaponReceiptSerial > R.CycleEjectRequest;
        if (Status != 3 && Ammo >= 0 && R.IsCurrent())
        {
            if (!bSuperseded)
            {
                R.Item.AmmoCount[0] = Ammo;
                R.Item.SpareAmmoCount[0] = Reserve;
            }
            if (R.bPumpPortPredicted)
            {
                R.PumpPortStage = (Status == 1 && Ammo == 0 && (bInteractiveReloads || bFreeWeaponCycling)) ? 1 : 0;
                R.bPumpPortPredicted = false;
            }
            if (Reloads != None)
            {
                if (Status == 1 && Reloads.LiveRounds != None) Reloads.LiveRounds.EmitWeapon(self, R.Item, R.CycleEjectCount,, true);
                if (Reloads.Pump != None && Reloads.Pump.Gun == R.Item) Reloads.Pump.LastAmmo = Ammo;
                if (Reloads.ManualAction != None && Reloads.ManualAction.Gun == R.Item) Reloads.ManualAction.LastAmmo = Ammo;
            }
        }
        AcknowledgeCycleEject(R.CycleEjectRequest);
        if (Status == 3 && R.bPumpPortPredicted) { R.bPumpPortPredicted = false; R.PumpPortStage = 0; }
        // No debit: the round stayed in the gun, so no local stroke that
        // opened on this request may complete as if it had left. The bound
        // action unlatches first; then the runtime's record of the open is
        // undone even if the action unbound (weapon switch, released rack)
        // while the receipt was outstanding.
        if (Status != 1)
        {
            if (Reloads != None && R.IsCurrent()) Reloads.CycleEjectRefused(R);
            R.UndoCycleEjectOpen();
        }
        R.CycleEjectOpen = 0;
        R.MechanismPending = 0; R.CycleEjectRequest = 0; R.CycleEjectCount = 0;
    }
}

simulated function ResetCyclePreferences()
{
    local int I;
    if (HandInventory != None && HandInventory.Input != None && HandInventory.Input.Reloads != None)
    {
        if (HandInventory.Input.Reloads.Pump != None) HandInventory.Input.Reloads.Pump.Unbind();
        if (HandInventory.Input.Reloads.ManualAction != None) HandInventory.Input.Reloads.ManualAction.Unbind();
    }
    if (!bInteractiveReloads && HeldInventory != None)
        for (I = 0; I < HeldInventory.Items.Length; ++I)
            if (HeldInventory.Items[I] != None)
            {
                HeldInventory.Items[I].bManualPumpPending = false;
                if (!bFreeWeaponCycling) HeldInventory.Items[I].PumpPortStage = 0;
            }
}

// Cosmetic, accepted-contact-only response. It never changes the controller,
// camera, weapon action state or authoritative damage.
simulated function ReceiveWeaponBlock(int Hand,vector Direction)
{
    local VRWeaponRuntime Runtime;
    local VRHandsBridge TargetBridge;
    if(!ExperimentalInteractionsEnabled() || Hand<0 || Hand>1 || Human==None || Human.Health<=0) return;
    TargetBridge=self;
    if(HandInventory!=None)
    {
        Runtime=HandInventory.GetHeldForHand(Hand);
        if(Runtime==None || Runtime.Presenter==None) return;
        TargetBridge=Runtime.Presenter;
    }
    if(TargetBridge.ActiveWeapon==None || !TargetBridge.bCalibrated) return;
    TargetBridge.WeaponBlockResponse=Normal(Direction)*2.0;
    TargetBridge.WeaponBlockResponseUntil=WorldInfo.RealTimeSeconds+0.12;
    QueueHandHaptic(1 << Hand, 0.8, 0.045);
}

simulated function NativeHandsUpdate()
{
    bNativeEnabled = NativeConnection > 0;
}

simulated function ApplyLocalBindings()
{
    local PlayerInput PlayerControls;
    local KeyBind Binding;
    local int I;
    local bool FoundJump, FoundUse;
    PlayerControls = PC.PlayerInput;
    if (PlayerControls == None) return;
    // The XR gamepad applies one rescaled look deadzone. KF2's profile value
    // is a hard cut on top of it, so turning jumped from stopped to moving.
    // The profile reapplies it after login; keep it cleared in memory only.
    if (KFPlayerInput(PlayerControls) != None) KFPlayerInput(PlayerControls).GamepadDeadzoneScale = 0;
    if (JumpBindIndex >= 0 && JumpBindIndex < PlayerControls.Bindings.Length
        && UseBindIndex >= 0 && UseBindIndex < PlayerControls.Bindings.Length
        && PlayerControls.Bindings[JumpBindIndex].Name == 'XboxTypeS_A' && PlayerControls.Bindings[JumpBindIndex].Command == "GBA_Jump"
        && PlayerControls.Bindings[UseBindIndex].Name == 'XboxTypeS_B' && PlayerControls.Bindings[UseBindIndex].Command == "GBA_Use") return;
    // A saved flat-screen controller layout can remap these pad events after
    // login. Keep the VR actions explicit in memory; SetBind would SaveConfig.
    for (I = 0; I < PlayerControls.Bindings.Length; ++I)
    {
        if (PlayerControls.Bindings[I].Name == 'XboxTypeS_A')
        {
            PlayerControls.Bindings[I].Command = "GBA_Jump";
            JumpBindIndex = I;
            FoundJump = true;
        }
        if (PlayerControls.Bindings[I].Name == 'XboxTypeS_B')
        {
            PlayerControls.Bindings[I].Command = "GBA_Use";
            UseBindIndex = I;
            FoundUse = true;
        }
    }
    if (!FoundJump)
    {
        Binding.Name = 'XboxTypeS_A'; Binding.Command = "GBA_Jump";
        PlayerControls.Bindings.AddItem(Binding);
        JumpBindIndex = PlayerControls.Bindings.Length - 1;
    }
    if (!FoundUse)
    {
        Binding.Name = 'XboxTypeS_B'; Binding.Command = "GBA_Use";
        PlayerControls.Bindings.AddItem(Binding);
        UseBindIndex = PlayerControls.Bindings.Length - 1;
    }
    if (!bControlsLogged)
    {
        bControlsLogged = true;
        `log("KF2VR_CONTROLS reload=A/X switch=Y jump=B interact=LeftTrigger selfHeal=RightTriggerAtTorso saved=false");
    }
}

simulated function int FilterWeaponButtons(int Pressed, int Active)
{
    // X/flashlight is one physical button. Latch its initial action until an
    // actual release, so changing the grip modifier cannot trigger another.
    ArmedButtons = (ArmedButtons | (~Pressed & 10)) & Active;
    if ((Active & 1) == 0)
    {
        ArmedButtons = ArmedButtons & ~5;
        LatchedXAction = 0;
    }
    else if ((Pressed & 5) == 0)
    {
        ArmedButtons = ArmedButtons | (Active & 5);
        LatchedXAction = 0;
    }
    else if ((ArmedButtons & 1) != 0 && LatchedXAction == 0)
        LatchedXAction = Pressed & Active & 5;
    return ((Pressed & 10) | LatchedXAction) & ArmedButtons;
}

simulated function name HandBone(int Index)
{
    return Index == 0 ? 'LeftHand_1stP' : 'RightHand_1stP';
}

simulated function int FindProfileByClassName(name ClassName)
{
    local int I;
    if (ClassName == '') return -1;
    for (I = 0; I < WeaponProfiles.Length; ++I)
        if (WeaponProfiles[I].WeaponClassName == ClassName) return I;
    return -1;
}

// The trader asks before any weapon exists, so by class name. Stock duals are
// judged by VRWeaponPair, which knows which of them convert on pickup.
static function bool HasAuthoredProfile(name ClassName)
{
    local int I;
    if (ClassName == '') return false;
    for (I = 0; I < default.WeaponProfiles.Length; ++I)
        if (default.WeaponProfiles[I].WeaponClassName == ClassName) return true;
    return false;
}

simulated function int FindControllerFitProfile(name ProfileId)
{
    local int I;
    if (ProfileId == '') return -1;
    for (I = 0; I < ControllerFitProfiles.Length; ++I)
        if (ControllerFitProfiles[I].ProfileId == ProfileId) return I;
    return -1;
}

// Index of the profile whose compiled fit "reset to default" must restore.
// Falls back to entry 0 so an unset or stale INI name still resets to a real
// profile default instead of silently doing nothing.
simulated function int ActiveControllerFitProfileIndex()
{
    local int Index;
    Index = FindControllerFitProfile(ActiveControllerFitProfile);
    if (Index >= 0) return Index;
    return ControllerFitProfiles.Length > 0 ? 0 : -1;
}

simulated function string ActiveControllerFitProfileLabel()
{
    local int Index;
    Index = ActiveControllerFitProfileIndex();
    return Index >= 0 ? ControllerFitProfiles[Index].Label : "NO PROFILE";
}

// Reads the active profile's authored fit. Returns false and leaves the out
// parameters alone when no profile is available, so a caller can keep the
// current fit rather than zeroing it.
simulated function bool GetActiveProfileDefaultFit(out float OutPitch, out float OutYaw, out float OutRoll)
{
    local int Index;
    Index = ActiveControllerFitProfileIndex();
    if (Index < 0) return false;
    OutPitch = ControllerFitProfiles[Index].FirearmPitchDegrees;
    OutYaw = ControllerFitProfiles[Index].FirearmYawDegrees;
    OutRoll = ControllerFitProfiles[Index].FirearmRollDegrees;
    return true;
}

// The calibration reset entry point. Restores pitch/yaw/roll from the active
// profile and deliberately leaves bUseQuest2GripProfile alone: the toggle is a
// user preference, not part of the fit.
simulated function bool ApplyActiveProfileDefaultFit()
{
    local float P, Y, R;
    if (!GetActiveProfileDefaultFit(P, Y, R)) return false;
    FirearmAimPitchDegrees = FClamp(P, -80, 80);
    FirearmAimYawDegrees = FClamp(Y, -80, 80);
    FirearmAimRollDegrees = FClamp(R, -80, 80);
    return true;
}

// IsA used to hand any subclass its parent's authored grip, so stock variants
// that ship their own first-person rig (the HRG Kaboomstick under the double
// barrel, the HRG buckshot revolver under the SW500, the dummy pistol under the
// 9mm) were reported supported on grips nobody had checked against their mesh.
// Identity is now the exact class, plus the subclasses audited into the table
// above. Every profile class is itself concrete, so nothing else regresses.
simulated function int FindWeaponProfile(KFWeapon W)
{
    local int I, Index;
    local VRProfileLookup Lookup;
    if (W == None) return -1;
    if (ProfileLookupTableLength != WeaponProfiles.Length + 1 || ProfileLookups.Length > 128)
    {
        ProfileLookups.Length = 0;
        ProfileLookupTableLength = WeaponProfiles.Length + 1;
    }
    for (I = 0; I < ProfileLookups.Length; ++I)
        if (ProfileLookups[I].Cls == W.Class) return ProfileLookups[I].Index;
    Index = FindProfileByClassName(W.Class.Name);
    if (Index < 0)
        for (I = 0; I < AuditedSubclasses.Length; ++I)
            if (AuditedSubclasses[I].SubclassName == W.Class.Name)
            {
                Index = FindProfileByClassName(AuditedSubclasses[I].ProfileClassName);
                break;
            }
    Lookup.Cls = W.Class; Lookup.Index = Index;
    ProfileLookups.AddItem(Lookup);
    return Index;
}

simulated function bool Supported(KFWeapon W)
{
    return FindWeaponProfile(W) >= 0;
}

simulated function bool DispatchManagedWeapon(KFWeapon W, int EventCode)
{
    return HandInventory != None && HandInventory.DispatchWeapon(W, EventCode);
}

// The network package supplies this seam without making KF2VR depend on it.
simulated function bool UsesNetworkDualWeapons() { return false; }
simulated function bool RequestNetworkHands(KFWeapon Left, KFWeapon Right, optional int CarryMask, optional int ShieldHandToken) { return false; }
simulated function int RequestNetworkGrenade(KFWeapon ProjectileOwner, class<KFProj_Grenade> GrenadeClass,
    int Hand, vector Position, vector ReleaseVelocity) { return 0; }
// 0: outstanding; 1: accepted; 2: refused; 3: stale/unavailable.
simulated function byte ReadNetworkGrenadeResult(int Request, KFPawn_Human Pawn) { return 3; }
simulated function bool NetworkGrenadePending() { return false; }
simulated function bool RequestNetworkDosh(vector Position, vector ReleaseVelocity) { return false; }
simulated function bool RequestNetworkThrownContact(KFWeapon W, int Hand, int Token,
    vector Position, vector ReleaseVelocity, optional bool bStop) { return false; }
simulated function bool RequestNetworkDeployable(KFWeapon W, int Hand, vector Position, vector ReleaseVelocity) { return false; }
// A local-only item left a hand fast enough to flinch a Zed it meets.
simulated function RequestThrownFlinch(vector Position, vector ReleaseVelocity)
{
    if (Role == ROLE_Authority && Human != None)
        class'VRThrownWeaponFlight'.static.BeginFlinch(PC, Human, Position, ReleaseVelocity);
}
simulated function int NetworkGrenadeCount() { return 0; }
simulated function bool ReadNetworkHands(out KFWeapon Left, out KFWeapon Right, out int CarryMask, optional out int ShieldHandToken) { return false; }
simulated function bool NetworkHandsPending() { return false; }
simulated function bool WorldDropNetworkAvailable() { return false; }
simulated function bool WorldDropNetworkBusy() { return false; }
simulated function int SendWorldDropRelease(KFWeapon W, int Hand, vector At, rotator Facing, vector Linear, vector Angular) { return 0; }
simulated function int SendWorldDropCatch(Actor Prop, int Hand) { return 0; }
simulated function int ReserveWorldDropContact(VRWorldDropPrediction Prediction, int Hand) { return 0; }
simulated function RegisterWorldTrick(VRWorldDropPrediction Prediction, byte EntryAction) {}
simulated function bool ResolveWorldTrickEntry(KFWeapon W, int Request, bool bAccepted) { return false; }
simulated function int RecordWorldDropRethrow(VRWorldDropPrediction Prediction) { return 0; }
simulated function UpdateWorldTricks() {}
simulated function byte ReadWorldDropResult(int Request, out byte Action, out byte Accepted,
    out KFWeapon W, out byte GripRole, out vector RootPosition, out quat RootRotation) { return 2; }
simulated function bool ConfigureWorldDrops(bool Enabled, float Delay, bool Support, bool Others, bool Recall) { return false; }
simulated function bool RecallWorldDrop(KFWeapon W) { return false; }
simulated function bool IsWorldDropRegistered(KFWeapon W) { return false; }
simulated function AbandonWorldDrops() {}

simulated function bool SupportCarryAvailable()
{
    return WorldInfo.NetMode == NM_Standalone;
}

// Shared eligibility for local acquisition and authority owner commands.
// The dedicated server can read these authored profiles without loading art.
static function bool SupportsCarryWeapon(KFWeapon W)
{
    local int I;
    if (W == None || class'VRCompoundBowAuthority'.static.Supports(W)) return false;
    for (I = 0; I < default.WeaponProfiles.Length; ++I)
        if (W.Class.Name == default.WeaponProfiles[I].WeaponClassName)
            return default.WeaponProfiles[I].bFirearm
                && (!default.WeaponProfiles[I].bOneHanded || W.Class == class'KFWeap_Pistol_Blunderbuss' || W.Class==class'KFWeap_SMG_G18')
                && !default.WeaponProfiles[I].bPhysicalDualGauntlets && default.WeaponProfiles[I].SupportBone != '';
    return false;
}
simulated function int BeginPhysicalSwing(int Hand)
{
    if (RootBridge != None) return RootBridge.BeginPhysicalSwing(Hand);
    if (Hand < 0 || Hand > 1 || PhysicalSwingSerial[Hand] >= MaxInt - 1) return 0;
    return ++PhysicalSwingSerial[Hand];
}

// Cosmetic pickup identity only; never consumes an inventory/action receipt.
simulated function int AllocateReloadPropSerial()
{
    if (RootBridge != None) return RootBridge.AllocateReloadPropSerial();
    if (ReloadPropSerial >= MaxInt - 1) return 0;
    return ++ReloadPropSerial;
}

simulated function bool RequestNetworkMeleeHit(byte FiringMode, Actor Victim, vector HitLocation, vector RayDir, name BoneName, KFWeapon SourceWeapon, int Hand, int SwingSerial, optional float DamageScale = 1.0, optional bool bShieldContact, optional bool bNoDismember, optional bool bExplosiveContact, optional bool bBluntContact, optional byte Part)
{
    if (RootBridge != None) return RootBridge.RequestNetworkMeleeHit(FiringMode, Victim, HitLocation, RayDir, BoneName, SourceWeapon, Hand, SwingSerial, DamageScale, bShieldContact, bNoDismember, bExplosiveContact, bBluntContact, Part);
    return false;
}
// A network client's Blast Brawlers gauntlet blast (VRBrawlerBlast).
simulated function bool RequestNetworkBrawlerBlast(KFWeapon W, int Hand, vector Origin, vector Dir)
{
    if (RootBridge != None) return RootBridge.RequestNetworkBrawlerBlast(W, Hand, Origin, Dir);
    return false;
}
simulated function bool RequestNetworkSeekerSights(KFWeapon W, bool bSighted)
{
    if (RootBridge != None) return RootBridge.RequestNetworkSeekerSights(W, bSighted);
    return false;
}
simulated function bool RequestNetworkScytheFold(KFWeapon W, bool bFolded)
{
    if (RootBridge != None) return RootBridge.RequestNetworkScytheFold(W, bFolded);
    return false;
}
simulated function bool RequestNetworkPhysicalDamage(Actor Victim, float DamageAmount, vector HitLocation, vector Momentum, class<DamageType> DamageType, name BoneName, int Hand, int SwingSerial)
{
    if (RootBridge != None) return RootBridge.RequestNetworkPhysicalDamage(Victim, DamageAmount, HitLocation, Momentum, DamageType, BoneName, Hand, SwingSerial);
    return false;
}
// A physical swing began (VRPhysicalMelee.BeginSwing): warn nearby Zeds the
// way a stock attack does (VRMeleeWarning, plan Q7). Authority warns here; a
// network client asks its server.
simulated function MeleeSwingWarning(KFWeapon SourceWeapon, byte Dir)
{
    if (RootBridge != None) { RootBridge.MeleeSwingWarning(SourceWeapon, Dir); return; }
    if (Human != None && Human.Role == ROLE_Authority) class'VRMeleeWarning'.static.Warn(Human, SourceWeapon, Dir);
    else RequestNetworkMeleeWarning(SourceWeapon, Dir);
}
simulated function bool RequestNetworkMeleeWarning(KFWeapon SourceWeapon, byte Dir)
{
    return false;
}
// Melee spec G10: the player's game states its guard (which yaw interval the
// held weapon covers, and a serial that steps each time the guard met a hit);
// the authority applies it when a Zed's hit lands.
simulated function bool RequestNetworkGuard(KFWeapon SourceWeapon, int Hand, bool bUp, int Yaw, int Half, byte MetSerial)
{
    local KFWeapon W;
    local vector From;
    local int Verdict;
    if (RootBridge != None) return RootBridge.RequestNetworkGuard(SourceWeapon, Hand, bUp, Yaw, Half, MetSerial);
    // The stock controller is in use (mutator-only solo): this bridge holds
    // the guard itself and VRBootstrap.NetDamage applies it. The network
    // bridge overrides this and sends it to its controller instead.
    if (PC == None || Human == None || Human.Role != ROLE_Authority) return false;
    if (LocalGuard == None) LocalGuard = new(self) class'VRGuardState';
    if (LocalGuard.State(Human, SourceWeapon, Hand, bUp, Yaw, Half, MetSerial))
    {
        Verdict = LocalGuard.BreakGrab(PC, W, From);
        if (Verdict > 0) PlayGuardEffect(W, 255, Verdict == 2, From, 0);
    }
    return true;
}
// Mutator-only solo: a hit on this bridge's player, from VRBootstrap.NetDamage.
function ApplyLocalGuard(out int Damage, class<DamageType> DamageType, Actor DamageCauser)
{
    local KFWeapon W;
    local byte BlockType;
    local vector From;
    local int Verdict, Before;
    if (LocalGuard == None || PC == None) return;
    Verdict = LocalGuard.Apply(PC, Damage, DamageType, DamageCauser, W, BlockType, From, Before);
    if (Verdict > 0) PlayGuardEffect(W, BlockType, Verdict == 2, From, Before);
}
// A network client's moving melee weapon met a Zed's attacking arm
// (VRPhysicalMelee.TryWeaponParry); the server validates and parries.
simulated function bool RequestNetworkMeleeParry(Pawn Victim, KFWeapon SourceWeapon)
{
    if (RootBridge != None) return RootBridge.RequestNetworkMeleeParry(Victim, SourceWeapon);
    return false;
}
// A network client's melee grip or shaft struck a Zed (VRPhysicalMelee
// item 12); the server bounds the blunt pommel hit and applies it.
simulated function bool RequestNetworkMeleePommel(Pawn Victim, float DamageAmount, vector HitLocation, vector Momentum, name BoneName, KFWeapon SourceWeapon, int Hand, int SwingSerial)
{
    if (RootBridge != None) return RootBridge.RequestNetworkMeleePommel(Victim, DamageAmount, HitLocation, Momentum, BoneName, SourceWeapon, Hand, SwingSerial);
    return false;
}
// A network client's fist guard asks its server to parry (VRFistGuard).
simulated function bool RequestNetworkFistParry(Pawn Victim, int Hand)
{
    if (RootBridge != None) return RootBridge.RequestNetworkFistParry(Victim, Hand);
    return false;
}
// Practice on a network client. The range itself lives on the server; these
// report its state and forward the practice page's commands to it.
simulated function bool NetworkPracticeAvailable()
{
    if (RootBridge != None) return RootBridge.NetworkPracticeAvailable();
    return false;
}
simulated function bool NetworkPracticeActive()
{
    if (RootBridge != None) return RootBridge.NetworkPracticeActive();
    return false;
}
simulated function bool NetworkSandboxActive()
{
    if (RootBridge != None) return RootBridge.NetworkSandboxActive();
    return false;
}
simulated function bool NetworkPracticeInvulnerable()
{
    if (RootBridge != None) return RootBridge.NetworkPracticeInvulnerable();
    return false;
}
simulated function bool RequestNetworkPractice(string Command)
{
    if (RootBridge != None) return RootBridge.RequestNetworkPractice(Command);
    return false;
}
simulated function bool NetworkGodMode()
{
    if (RootBridge != None) return RootBridge.NetworkGodMode();
    return false;
}
simulated function bool RequestNetworkGodMode(bool bOn)
{
    if (RootBridge != None) return RootBridge.RequestNetworkGodMode(bOn);
    return false;
}
simulated function bool RequestNetworkKnockdown(KFPawn_Monster M, vector Nudge)
{
    if (RootBridge != None) return RootBridge.RequestNetworkKnockdown(M, Nudge);
    return false;
}
simulated function bool RequestNetworkReleaseGrab(KFPawn_Monster M, int Hand, optional vector Throw)
{
    if (RootBridge != None) return RootBridge.RequestNetworkReleaseGrab(M, Hand, Throw);
    return false;
}
simulated function bool RequestNetworkGrabHold(KFPawn_Monster M, name BoneName, int Hand, vector Palm, rotator HandRotation, optional bool bStanding)
{
    if (RootBridge != None) return RootBridge.RequestNetworkGrabHold(M, BoneName, Hand, Palm, HandRotation, bStanding);
    return false;
}

simulated function BeginMenuWorldRender()
{
    local GFxObject.ASDisplayInfo Display;
    EndMenuRender();
    RefreshMenuState();
    if (NativeMenuActive == 0 || PC.MyGFxManager.ManagerObject == None) return;
    MenuRenderManager = PC.MyGFxManager;
    MenuRenderViewport = LocalPlayer(PC.Player).ViewportClient;
    if (MenuRenderViewport == None) { MenuRenderManager = None; return; }
    MenuRenderRoot = MenuRenderManager.ManagerObject;
    Display = MenuRenderRoot.GetDisplayInfo();
    bMenuRenderRootVisible = Display.Visible;
    MenuRenderMovieHUD = PC.MyGFxHUD;
    if (MenuRenderMovieHUD != None)
    {
        MenuRenderHUDRoot = MenuRenderMovieHUD.KFGXHUDManager;
        if (MenuRenderHUDRoot != None)
        {
            Display = MenuRenderHUDRoot.GetDisplayInfo();
            bMenuRenderHUDVisible = Display.Visible;
        }
        bMenuRenderHUDDisable = MenuRenderMovieHUD.bDisableWorldRendering;
        bMenuRenderHUDCapture = MenuRenderMovieHUD.bCaptureWorldRendering;
    }
    MenuRenderHUD = PC.myHUD;
    if (MenuRenderHUD != None) bMenuRenderShowHUD = MenuRenderHUD.bShowHUD;
    bMenuRenderManagerDisable = MenuRenderManager.bDisableWorldRendering;
    bMenuRenderManagerCapture = MenuRenderManager.bCaptureWorldRendering;
    bMenuRenderViewportDisable = MenuRenderViewport.bDisableWorldRendering;
    bMenuRenderViewportCaptured = MenuRenderViewport.bCapturedWorldRendering;
    NativeMenuRenderStage = 1;
    // Hide the display trees, not the movie registration or input focus. The
    // viewport also scans each movie's world-render flags, so scope both.
    MenuRenderRoot.SetVisible(false);
    MenuRenderManager.bDisableWorldRendering = false;
    MenuRenderManager.bCaptureWorldRendering = false;
    if (MenuRenderHUDRoot != None) MenuRenderHUDRoot.SetVisible(false);
    if (MenuRenderMovieHUD != None)
    {
        MenuRenderMovieHUD.bDisableWorldRendering = false;
        MenuRenderMovieHUD.bCaptureWorldRendering = false;
    }
    if (MenuRenderHUD != None) MenuRenderHUD.bShowHUD = false;
    MenuRenderViewport.bDisableWorldRendering = false;
    MenuRenderViewport.bCapturedWorldRendering = false;
}

simulated function BeginMenuImageRender()
{
    if (NativeMenuRenderStage != 1 || MenuRenderManager == None || MenuRenderViewport == None) return;
    MenuRenderRoot.SetVisible(bMenuRenderRootVisible);
    MenuRenderManager.bDisableWorldRendering = true;
    MenuRenderManager.bCaptureWorldRendering = false;
    MenuRenderViewport.bDisableWorldRendering = true;
    MenuRenderViewport.bCapturedWorldRendering = false;
    NativeMenuRenderStage = 2;
}

simulated function EndMenuRender()
{
    if (NativeMenuRenderStage != 0)
    {
        NativeMenuRenderStage = 0;
        if (MenuRenderRoot != None) MenuRenderRoot.SetVisible(bMenuRenderRootVisible);
        if (MenuRenderHUDRoot != None) MenuRenderHUDRoot.SetVisible(bMenuRenderHUDVisible);
        if (MenuRenderManager != None)
        {
            MenuRenderManager.bDisableWorldRendering = bMenuRenderManagerDisable;
            MenuRenderManager.bCaptureWorldRendering = bMenuRenderManagerCapture;
        }
        if (MenuRenderMovieHUD != None)
        {
            MenuRenderMovieHUD.bDisableWorldRendering = bMenuRenderHUDDisable;
            MenuRenderMovieHUD.bCaptureWorldRendering = bMenuRenderHUDCapture;
        }
        if (MenuRenderHUD != None) MenuRenderHUD.bShowHUD = bMenuRenderShowHUD;
        if (MenuRenderViewport != None)
        {
            MenuRenderViewport.bDisableWorldRendering = bMenuRenderViewportDisable;
            MenuRenderViewport.bCapturedWorldRendering = bMenuRenderViewportCaptured;
        }
    }
    MenuRenderRoot = None;
    MenuRenderHUDRoot = None;
    MenuRenderManager = None;
    MenuRenderMovieHUD = None;
    MenuRenderHUD = None;
    MenuRenderViewport = None;
}

simulated function bool DispatchManagedSprint(bool bNewSprintStatus)
{
    return HandInventory != None && HandInventory.SetSprinting(bNewSprintStatus);
}

simulated function UpdateMedicTargetLock(KFWeap_MedicBase W)
{
    class'VRMedicTargeting'.static.Update(self, W);
}

simulated function bool UsesFirearmProfile(KFWeapon W)
{
    local int ProfileIndex;
    ProfileIndex = FindWeaponProfile(W);
    return ProfileIndex >= 0 && WeaponProfiles[ProfileIndex].bFirearm;
}

// -1 means ordinary stock handling (tools/unmanaged items), 0 hip, 1 sighted.
// Native captures this once per synchronous shot and reuses it for spread and
// recoil. The normal stock recoil integration asks for current grip policy too.
simulated function int GetWeaponHandlingPolicy(KFWeapon W)
{
    local int ProfileIndex, OtherHand;
    local VRWeaponRuntime R;
    if (NativeHandlingEnabled != 1 || NativeConnection == 0 || PC == None || Human == None
        || PC.Pawn != Human || !IsLocalVRContext() || W == None || W.bDeleteMe
        || W.Instigator != Human || W.InvManager != Human.InvManager) return -1;
    ProfileIndex = FindWeaponProfile(W);
    if (ProfileIndex < 0 || !WeaponProfiles[ProfileIndex].bFirearm) return -1;
    if (HeldInventory != None) R = HeldInventory.FindItem(W);
    if (R != None)
    {
        if (!R.IsCurrent() || R.PrimaryHand < 0 || R.PrimaryHand > 1
            || HeldInventory.GetPrimary(R.PrimaryHand) != R) return -1;
        if (WeaponProfiles[ProfileIndex].bOneHanded && !WeaponProfiles[ProfileIndex].bPistolBrace) return 1;
        if (R.HasValidSupport()) return 1;
        // A pistol in each hand is the dual stance stock aims down sights
        // with; neither hand is free to brace, so the pair counts as sighted
        // (Gunslinger Shoot'n'Move, sighted spread and recoil).
        return int(WeaponProfiles[ProfileIndex].bPistolBrace && IsHeldPistol(HeldInventory.GetPrimary(1 - R.PrimaryHand)));
    }
    if (W != ActiveWeapon || W != Human.Weapon || WeaponHand < 0 || WeaponHand > 1
        || Hands[WeaponHand].Item != W) return -1;
    if (WeaponProfiles[ProfileIndex].bOneHanded && !WeaponProfiles[ProfileIndex].bPistolBrace) return 1;
    OtherHand = 1 - WeaponHand;
    return int(bCalibrated && !IsWeaponReadying(W) && !bReadyPoseSettling
        && (NativeValidMask & 3) == 3 && (NativeGripActiveMask & 3) == 3 && (NativeGripMask & 3) == 3
        && Hands[WeaponHand].bGrip && Hands[OtherHand].bGrip && Hands[OtherHand].Item == None
        && Hands[OtherHand].SupportOwner == WeaponHand);
}

simulated function bool IsHeldPistol(VRWeaponRuntime R)
{
    local int ProfileIndex;
    if (R == None || R.Item == None || R.Item.bDeleteMe || !R.IsCurrent()) return false;
    ProfileIndex = FindWeaponProfile(R.Item);
    return ProfileIndex >= 0 && WeaponProfiles[ProfileIndex].bFirearm && WeaponProfiles[ProfileIndex].bOneHanded;
}

simulated function VRPerkContext GetPerkContext()
{
    if (PerkContext == None) PerkContext = new(self) class'VRPerkContext';
    PerkContext.Bind(Human);
    return PerkContext;
}

// Each held item's grip, kept current on this machine and, online, reported
// to the server whenever it changes: the server judges perks by it.
simulated function UpdatePerkGrips()
{
    local int Hand, Policy;
    local KFWeapon W;
    // A respawned body gets a new server ledger; resend at a low rate so a
    // lost or early report still converges.
    if (WorldInfo.RealTimeSeconds - SentGripTime > 2.0)
    {
        SentGripTime = WorldInfo.RealTimeSeconds;
        SentGripItem[0] = None; SentGripItem[1] = None;
    }
    for (Hand = 0; Hand < 2; ++Hand)
    {
        W = Hands[Hand].Item;
        Policy = W != None ? GetWeaponHandlingPolicy(W) : -1;
        if (W != None) GetPerkContext().SetGrip(W, Policy);
        if (W == SentGripItem[Hand] && Policy == SentGrip[Hand]) continue;
        if (W == None || RequestNetworkGrip(W, Policy) || WorldInfo.NetMode != NM_Client)
        {
            SentGripItem[Hand] = W;
            SentGrip[Hand] = Policy;
        }
    }
}

simulated function bool RequestNetworkGrip(KFWeapon W, int Policy)
{
    if (RootBridge != None) return RootBridge.RequestNetworkGrip(W, Policy);
    return false;
}

// Solo uses the same authority transaction as the owner-channel server.
// Client subclasses route these calls; this base never predicts ammunition.
simulated function NativeBowClientGate() { NativeBowVersion = 0; }

simulated function bool BowClientAvailable()
{
    if (RootBridge != None) return RootBridge.BowClientAvailable();
    NativeBowVersion = 0;
    NativeBowClientGate();
    return NativeBowVersion == 1;
}

simulated function bool BowLocalContext(KFWeapon W, int Hand)
{
    local VRWeaponRuntime R;
    if (RootBridge != None) return RootBridge.BowLocalContext(W, Hand);
    if (Hand < 0 || Hand > 1 || !class'VRCompoundBowAuthority'.static.Supports(W)
        || HandInventory == None || HeldInventory == None || HandInventory.Input == None
        || !HandInventory.Input.ContextValid() || HandInventory.Input.IsSelectorOpen(0)
        || HandInventory.Input.IsSelectorOpen(1) || NativeHeadTracked == 0
        || (NativeValidMask & 3) != 3 || (NativeTriggerActiveMask & 3) != 3
        || (NativeGripActiveMask & 3) != 3 || HeldInventory.GetPrimary(1 - Hand) != None
        || HeldInventory.GetSupport(1 - Hand) != None) return false;
    R = HeldInventory.GetPrimary(Hand);
    return R != None && R.Item == W && R.IsCurrent() && R.NativePoseReady == 1
        && R.PoseOwnershipRevision == R.OwnershipRevision
        && R.PoseSequence > 0 && R.PoseSequence == HeldInventory.PoseSequence;
}

simulated function bool BowReleaseAvailable(KFWeapon W)
{
    if (RootBridge != None) return RootBridge.BowReleaseAvailable(W);
    if (WorldInfo.NetMode == NM_Client || Human == None || Human.Role != ROLE_Authority
        || PC == None || PC.Pawn != Human || !class'VRCompoundBowAuthority'.static.Supports(W)
        || !BowClientAvailable()) return false;
    if (BowAuthority != None && (BowAuthority.Human != Human || BowAuthority.Controller != PC || BowAuthority.Gun != W))
    {
        // An owned prior bow keeps its fence; don't silently retarget it.
        if (BowAuthority.Human == Human && BowAuthority.OwnsWeapon()) return false;
        BowAuthority = None;
    }
    if (BowAuthority == None)
    {
        BowAuthority = new(self) class'VRCompoundBowAuthority';
        BowAuthority.Human = Human; BowAuthority.Controller = PC;
        BowAuthority.Gun = KFWeap_Bow_CompoundBow(W);
    }
    // Schemas are immutable for the pinned adapter. Release revalidates the
    // native seam before entering stock charge; presentation need not walk it.
    return BowAuthority.NativeVersion == 1 || BowAuthority.Available();
}

simulated function bool BowCaptureRelease(KFWeapon W, int Hand, out VRCompoundBowAuthority.VRBowReleaseIdentity Identity)
{
    local VRCompoundBowAuthority.VRBowReleaseIdentity Empty;
    if (RootBridge != None) return RootBridge.BowCaptureRelease(W, Hand, Identity);
    Identity = Empty;
    if (!BowReleaseAvailable(W) || !BowLocalContext(W, Hand) || !BowAuthority.Ready()) return false;
    Identity.Revision = HeldInventory.GetPrimary(Hand).OwnershipRevision;
    Identity.ReferenceEpoch = NativeCalibrationEpoch;
    Identity.CalibrationEpoch = NativeCalibrationEpoch;
    return true;
}

simulated function int BowRelease(KFWeapon W, int Hand, byte Mode, VRCompoundBowAuthority.VRBowReleaseIdentity Identity,
    vector Origin, rotator Aim, float Tension)
{
    if (RootBridge != None) return RootBridge.BowRelease(W, Hand, Mode, Identity, Origin, Aim, Tension);
    if (!BowReleaseAvailable(W) || !BowLocalContext(W, Hand) || BowRequest >= MaxInt - 1
        || Identity.Revision != HeldInventory.GetPrimary(Hand).OwnershipRevision
        || Identity.CalibrationEpoch != NativeCalibrationEpoch || Identity.ReferenceEpoch != NativeCalibrationEpoch
        || Identity.WorldEpoch != 0 || Identity.ConnectionEpoch != 0 || Identity.PawnEpoch != 0) return 0;
    ++BowRequest;
    BowAuthority.Release(BowRequest, Mode, Origin, Aim, Tension, HeadPosition);
    return BowRequest;
}

simulated function bool BowReleaseRead(KFWeapon W, int Request, out byte Status, out int Ammo)
{
    if (RootBridge != None) return RootBridge.BowReleaseRead(W, Request, Status, Ammo);
    Status = 0; Ammo = 0;
    if (BowAuthority == None || BowAuthority.Human != Human || BowAuthority.Gun != W
        || Request <= 0 || BowAuthority.RequestId != Request
        || BowAuthority.Status == class'VRCompoundBowAuthority'.const.Releasing) return false;
    Status = byte(BowAuthority.Status);
    if (W != None && !W.bDeleteMe) Ammo = W.AmmoCount[0];
    return true;
}

simulated function bool VampireAvailable()
{
    if (RootBridge != None) return RootBridge.VampireAvailable();
    if (WorldInfo.NetMode == NM_Client || Human == None || Human.Role != ROLE_Authority
        || PC == None || PC.Pawn != Human) return false;
    if (VampireAuthority != None && VampireAuthority.Human != Human)
    {
        VampireAuthority.Cancel(VampireAuthority.SessionId, true);
        VampireAuthority = None;
    }
    if (VampireAuthority == None)
    {
        VampireAuthority = new(self) class'VRVampireReloadAuthority';
        VampireAuthority.Human = Human; VampireAuthority.Controller = PC;
    }
    VampireAuthority.NativeVampireReloadGate();
    return VampireAuthority.NativeVersion == 1;
}

simulated function bool VampireManaged()
{
    if (RootBridge != None) return RootBridge.VampireManaged();
    return Human != None && PC != None && PC.Pawn == Human
        && VampireAuthority != None && VampireAuthority.Human == Human
        && VampireAuthority.NativeFence == 1;
}

simulated function int VampireBegin(KFWeapon W, int Hand, bool bStock, optional bool bLoseAmmo)
{
    if (!VampireAvailable() || VampireRequest >= MaxInt - 1) return 0;
    ++VampireRequest;
    if (!VampireAuthority.Begin(Human, W, VampireRequest, bStock, bLoseAmmo)) return 0;
    return VampireRequest;
}

simulated function bool VampireRead(KFWeapon W, int Request, out int Session,
    out byte Status, out int Ammo, out int Reserve)
{
    if (VampireAuthority == None || VampireAuthority.Gun != W
        || VampireAuthority.SessionId != Request || VampireAuthority.Human != Human) return false;
    VampireAuthority.Tick();
    Session = VampireAuthority.SessionId; Status = byte(VampireAuthority.Status);
    Ammo = W.AmmoCount[0]; Reserve = W.SpareAmmoCount[0];
    return true;
}

simulated function bool VampireRemoveMagazine(KFWeapon W, int Request, int Session)
{
    return VampireAuthority != None && VampireAuthority.Gun == W
        && Request == Session && VampireAuthority.SessionId == Session
        && VampireAuthority.RemoveMagazine(Session);
}

simulated function bool VampireCommit(KFWeapon W, int Request, int Session, optional int Maximum)
{
    return VampireAuthority != None && VampireAuthority.Gun == W
        && Request == Session && VampireAuthority.SessionId == Session
        && VampireAuthority.Commit(Session, Maximum);
}

simulated function VampireCancel(KFWeapon W, int Request, int Session)
{
    if (VampireAuthority != None && VampireAuthority.Gun == W
        && VampireAuthority.SessionId == Request) VampireAuthority.Cancel(Request);
}

// The split pair remains the sole reserve owner in solo and online play.
// Network subclasses replace transport; neither path predicts ammunition.
simulated function bool PairedReloadAvailable()
{
    if (RootBridge != None) return RootBridge.PairedReloadAvailable();
    return WorldInfo.NetMode != NM_Client && Human != None && Human.Role == ROLE_Authority
        && PC != None && PC.Pawn == Human && Human.Health > 0;
}

simulated function Object PairedReloadLifetime()
{
    if (RootBridge != None) return RootBridge.PairedReloadLifetime();
    return Human;
}

simulated function int PairedReloadEpoch(int Kind)
{
    if (RootBridge != None) return RootBridge.PairedReloadEpoch(Kind);
    return 0;
}

simulated function bool CylinderEjectionPending(int Hand)
{
    if (RootBridge != None) return RootBridge.CylinderEjectionPending(Hand);
    return HandInventory != None && HandInventory.Input != None && HandInventory.Input.Reloads != None
        && HandInventory.Input.Reloads.RevolverRounds != None
        && HandInventory.Input.Reloads.RevolverRounds.PendingForHand(Hand);
}

// Realistic ammo, authority side. A removed magazine leaves Kept rounds in
// the gun and records the Lost ones against that weapon; a pickup may return
// at most that many to its reserve, capped at the weapon's maximum.
static function int ApplyMagazineRemoved(KFWeapon W, int Kept, int Lost, bool bLocalOwner,
    out array<KFWeapon> BudgetWeapons, out array<int> BudgetRounds)
{
    local int Before, I;
    if (W == None || W.bDeleteMe || Kept < 0 || Lost <= 0) return 0;
    Before = W.AmmoCount[0];
    if (Before > Kept) { Lost = Min(Lost, Before - Kept); W.AmmoCount[0] = Kept; }
    else if (!bLocalOwner) return 0;
    Lost = Min(Lost, W.MagazineCapacity[0]);
    I = BudgetWeapons.Find(W);
    if (I < 0) { I = BudgetWeapons.Length; BudgetWeapons.AddItem(W); BudgetRounds.AddItem(0); }
    BudgetRounds[I] = Min(BudgetRounds[I] + Lost, Max(W.GetMaxAmmoAmount(0), W.MagazineCapacity[0]));
    return Lost;
}

simulated function bool PrepareMagazineAuthority()
{
    if (WorldInfo.NetMode == NM_Client || Human == None || Human.Health <= 0) return false;
    if (MagazineAuthority != None && MagazineAuthority.Human != Human) MagazineAuthority = None;
    if (MagazineAuthority == None)
    {
        MagazineAuthority = new(self) class'VRMagazineAuthority';
        if (!MagazineAuthority.Initialize(self)) { MagazineAuthority = None; return false; }
    }
    return MagazineAuthority.Human == Human;
}

// Admission only: an accepted request remains busy until its owner reads it.
simulated function bool MagazineActionBusy()
{
    if (RootBridge != None) return RootBridge.MagazineActionBusy();
    return MagazineAuthority != None && MagazineAuthority.Human == Human && MagazineAuthority.Pending != 0;
}

// Whether a magazine request could be admitted now. False means wait and ask
// again; only a submitted request's refusal is the authority's verdict.
simulated function bool MagazineActionAdmissible(byte Action, KFWeapon W, optional int PairSession)
{
    if (RootBridge != None) return RootBridge.MagazineActionAdmissible(Action, W, PairSession);
    return !MagazineActionBusy();
}

simulated function int BeginMagazineRemoval(KFWeapon W, int Kept, bool bLose, optional int PairSession)
{
    if (RootBridge != None) return RootBridge.BeginMagazineRemoval(W, Kept, bLose, PairSession);
    return PrepareMagazineAuthority() ? MagazineAuthority.Remove(W, Kept, bLose, PairSession) : 0;
}

simulated function int SecondaryMagazineAction(byte Action, KFWeapon W, int Kept, bool Lose)
{
    if (RootBridge != None) return RootBridge.SecondaryMagazineAction(Action, W, Kept, Lose);
    return PrepareMagazineAuthority() ? MagazineAuthority.SecondaryAction(Action, W, Kept, Lose) : 0;
}

simulated function int RequestMagazineAction(byte Action, int Hand, KFWeapon SourceW,
    int Token, KFWeapon TargetW, byte Side, int ExpectedRemaining, optional VRWorldDropMagazine WorldProp)
{
    if (RootBridge != None) return RootBridge.RequestMagazineAction(Action, Hand, SourceW, Token, TargetW, Side, ExpectedRemaining, WorldProp);
    return PrepareMagazineAuthority() ? MagazineAuthority.Request(Action, Hand, SourceW, Token, TargetW, Side, WorldProp) : 0;
}

simulated function byte ReadMagazineAction(int Request, out byte Action, out byte Accepted,
    out KFWeapon TargetW, out int Actual, out int Remaining, out byte Retired)
{
    if (RootBridge != None) return RootBridge.ReadMagazineAction(Request, Action, Accepted, TargetW, Actual, Remaining, Retired);
    if (MagazineAuthority == None) return 2;
    return MagazineAuthority.Read(Request, Action, Accepted, TargetW, Actual, Remaining, Retired);
}

simulated function PublishMagazinePresentation(int Token, vector At, rotator Facing,
    vector Velocity, float Scale, optional VRWorldDropMagazine WorldProp,
    optional vector ExitAxis, optional float ExitDistance, optional int ExitHand=-1)
{
    if (RootBridge != None) { RootBridge.PublishMagazinePresentation(Token, At, Facing, Velocity, Scale, WorldProp, ExitAxis, ExitDistance, ExitHand); return; }
    if (MagazineAuthority != None) MagazineAuthority.PublishPresentation(Token, At, Facing, Velocity, Scale, WorldProp, ExitAxis, ExitDistance, ExitHand);
}

simulated function AbandonMagazineActions()
{
    if (RootBridge != None) { RootBridge.AbandonMagazineActions(); return; }
    if (MagazineAuthority != None) MagazineAuthority.Abandon();
}

simulated function ReportMagazineRemoved(KFWeapon W, int Kept, int Lost)
{
    if (RootBridge != None) { RootBridge.ReportMagazineRemoved(W, Kept, Lost); return; }
    if (WorldInfo.NetMode == NM_Client || W == None || W.Instigator != Human) return;
    ApplyMagazineRemoved(W, Kept, Lost, true, MagazineBudgetWeapons, MagazineBudgetRounds);
}

simulated function bool PairedReloadMailboxBusy(int Hand)
{
    if (RootBridge != None) return RootBridge.PairedReloadMailboxBusy(Hand);
    return HandInventory != None && HandInventory.Input != None && HandInventory.Input.Reloads != None
        && HandInventory.Input.Reloads.PairedMailboxBusy(Hand);
}

simulated function int PairedReloadBegin(KFWeapon W, int Hand, optional bool bStock, optional bool bRealistic,
    optional bool bSwingOut, optional bool bLoseAmmo)
{
    local VRWeaponPair Pair;
    if (RootBridge != None) return RootBridge.PairedReloadBegin(W, Hand, bStock, bRealistic, bSwingOut, bLoseAmmo);
    if (!PairedReloadAvailable() || Hand < 0 || Hand > 1 || PairedReloadMailboxBusy(Hand) || CylinderEjectionPending(Hand) || W == None
        || Hands[Hand].Item != W || (NativeValidMask & (1 << Hand)) == 0
        || PairedReloadRequest >= MaxInt - 1) return 0;
    Pair = class'VRWeaponPair'.static.ForMember(W);
    if (Pair == None || Pair.Human != Human || !Pair.IsMember(W)) return 0;
    if (PairedReloadItems[Hand] != None)
        PairedReloadCancel(PairedReloadItems[Hand], PairedReloadRequests[Hand], PairedReloadRequests[Hand]);
    ++PairedReloadRequest;
    if (!Pair.BeginPhysicalReload(W, PairedReloadRequest, bStock, bRealistic, bSwingOut, bLoseAmmo)) return 0;
    PairedReloadItems[Hand] = W;
    PairedReloadRequests[Hand] = PairedReloadRequest;
    return PairedReloadRequest;
}

simulated function bool PairedReloadRead(KFWeapon W, int BeginRequest, out int Session,
    out byte Status, out int Ammo, out int Reserve, optional out byte Ejected)
{
    local int Hand;
    local VRWeaponPair Pair;
    if (RootBridge != None) return RootBridge.PairedReloadRead(W, BeginRequest, Session, Status, Ammo, Reserve, Ejected);
    if (W == None || BeginRequest <= 0) return false;
    for (Hand = 0; Hand < 2; ++Hand)
        if (PairedReloadItems[Hand] == W && PairedReloadRequests[Hand] == BeginRequest) break;
    if (Hand >= 2) return false;
    Pair = class'VRWeaponPair'.static.ForMember(W);
    if (Pair == None || Pair.Role != ROLE_Authority) return false;
    if (!PairedReloadAvailable() || Hands[Hand].Item != W
        || (NativeValidMask & (1 << Hand)) == 0)
        Pair.CancelPhysicalReload(W, BeginRequest);
    Session = BeginRequest;
    Status = byte(Pair.PhysicalReloadStatus(W, BeginRequest));
    Ammo = W.AmmoCount[0];
    Reserve = Pair.SharedReserve(W);
    Ejected = byte(Pair.CylinderWasEjected(W, BeginRequest));
    return true;
}

simulated function bool PairedReloadEject(KFWeapon W, int BeginRequest, int Session)
{
    local byte Status;
    local int CurrentSession, Ammo, Reserve;
    local VRWeaponPair Pair;
    if (RootBridge != None) return RootBridge.PairedReloadEject(W, BeginRequest, Session);
    if (Session != BeginRequest || !PairedReloadRead(W, BeginRequest, CurrentSession, Status, Ammo, Reserve)
        || Status != 1) return false;
    Pair = class'VRWeaponPair'.static.ForMember(W);
    return Pair != None && Pair.EjectPhysicalCylinder(W, Session);
}

simulated function bool PairedReloadCommit(KFWeapon W, int BeginRequest, int Session, optional bool bNoLoad, optional int Maximum)
{
    local byte Status;
    local int CurrentSession, Ammo, Reserve;
    local VRWeaponPair Pair;
    if (RootBridge != None) return RootBridge.PairedReloadCommit(W, BeginRequest, Session, bNoLoad, Maximum);
    if (Session != BeginRequest || !PairedReloadRead(W, BeginRequest, CurrentSession, Status, Ammo, Reserve)
        || Status != 1) return false;
    Pair = class'VRWeaponPair'.static.ForMember(W);
    return Pair != None && Pair.CommitPhysicalReload(W, Session, bNoLoad, Maximum);
}

// A physical session's stock reload ended on the owner's own timing. Only a
// network client tells its authority (KF2VRNetHandsBridge); Solo and a listen
// host already share that actor.
simulated function NotifyPhysicalReloadEnded(KFWeapon W)
{
    if (RootBridge != None) RootBridge.NotifyPhysicalReloadEnded(W);
}

simulated function PairedReloadCancel(KFWeapon W, int BeginRequest, int Session)
{
    local VRWeaponPair Pair;
    if (RootBridge != None) { RootBridge.PairedReloadCancel(W, BeginRequest, Session); return; }
    if (W == None || BeginRequest <= 0) return;
    Pair = class'VRWeaponPair'.static.ForMember(W);
    if (Pair != None && Pair.Role == ROLE_Authority) Pair.CancelPhysicalReload(W, BeginRequest);
}

// Native: a managed item's FireAmmunition. Online clients only need the
// current-weapon half (client-side spread, Tight Choke); the authority also
// latches the grip the shot was fired with for its later hits.
simulated function NativePerkFire(KFWeapon W)
{
    local VRPerkContext C;
    C = GetPerkContext();
    if (W != None && W.Instigator == Human && W.InvManager == Human.InvManager)
    {
        C.SetGrip(W, GetWeaponHandlingPolicy(W));
        C.RecordShot(W);
    }
    C.Begin(W, C.ShotGrip(W), true);
}

// Native, authority only: before projectile Init, with a spawn-return fallback.
function NativePerkProjectile(Projectile P)
{
    GetPerkContext().RecordProjectile(P);
}

// Native, authority only: a Zed's TakeDamage instigated by this player.
function NativePerkDamage(Actor Causer)
{
    local VRPerkContext C;
    local KFWeapon W;
    C = GetPerkContext();
    W = class'VRPerkContext'.static.ItemFromCauser(Causer);
    C.Begin(W, C.DamageGrip(Causer));
}

// Native, authority only: this pawn's UpdateGroundSpeed.
function NativePerkMovement()
{
    local VRPerkContext C;
    C = GetPerkContext();
    C.Begin(C.ChooseMovementItem(Hands[0].Item, Hands[1].Item), -1);
}

simulated function NativePerkEnd()
{
    if (PerkContext != None) PerkContext.End();
}

// The Seeker Six searches, guides and draws locks only while sighted. VR has
// no sight gesture, so LOCK-ON counts as sighted: the tracked barrel locks.
// The Rail Gun's targeting component likewise locks only while sighted, and
// only in its default AUTO mode (MANUAL has no targeting flags).
simulated function bool IsSeekerLockOn(KFWeapon W)
{
    return ((KFWeap_RocketLauncher_Seeker6(W) != None || KFWeap_HRG_Locust(W) != None) && W.bUseAltFireMode)
        || (KFWeap_Rifle_RailGun(W) != None && !W.bUseAltFireMode)
        || (KFWeap_SMG_G18(W) != None && bRiotShieldRaised);
}

// Riot Shield (melee spec G8): the shield's face is the guard. The shield
// rides the off hand (VRRiotShield); lifted in front of the chest or face it
// covers a wide cone around the direction from the head to that hand, stated
// to the authority like any other guard (RequestNetworkGuard). The stock
// iron-sight raise and its facing test are not used. It never parries.
simulated function UpdateRiotShield()
{
    local KFWeap_SMG_G18 W;
    local VRWeaponRuntime R;
    local int Off;
    local vector Forward, Rel;
    local rotator Facing;
    local bool bRaise;
    Off = -1;
    if (HeldInventory!=None)
    {
        R=HeldInventory.GetSupport(0);
        if (R==None || KFWeap_SMG_G18(R.Item)==None) R=HeldInventory.GetSupport(1);
        if (R!=None) W=KFWeap_SMG_G18(R.Item);
    }
    if (W!=None && R.NativeShieldReady==1 && R.ShieldPoseSequence==HeldInventory.PoseSequence)
    {
        Off=R.SupportHand;
        Facing.Yaw=Human.Rotation.Yaw; Forward=vector(Facing);
        Rel=PalmPosition(Off)-HeadPosition;
        bRaise=(Rel dot Forward)>(bRiotShieldRaised ? 6.0 : 12.0)
            && Rel.Z>(bRiotShieldRaised ? -42.0 : -32.0);
    }
    if (W != None)
    {
        if (W.bUsingSights) { W.bUsingSights = false; RequestNetworkSeekerSights(W, false); }
        if (bRaise != bRiotShieldRaised || W != RiotShieldWeapon
            || (bRaise && WorldInfo.RealTimeSeconds - RiotShieldGuardSent >= 0.05))
        {
            Rel.Z = 0;
            RiotShieldGuardSent = WorldInfo.RealTimeSeconds;
            RequestNetworkGuard(W, Off, bRaise, rotator(Rel).Yaw & 65535, RiotShieldGuardHalf, 0);
        }
    }
    RiotShieldWeapon = W;
    if (bRaise == bRiotShieldRaised) return;
    bRiotShieldRaised = bRaise;
    if (W == None) return;
    if (Off >= 0) class'VRMeleeControls'.static.Pulse(self, 1 << Off, bRaise ? 0.45 : 0.2, 0.04);
}

simulated function UpdateSeekerLockOn()
{
    local KFWeapon W;
    local bool bLock;
    if (Human == None || Human.InvManager == None) return;
    foreach Human.InvManager.InventoryActors(class'KFWeapon', W)
    {
        if (KFWeap_RocketLauncher_Seeker6(W) == None && KFWeap_HRG_Locust(W) == None
            && KFWeap_Rifle_RailGun(W) == None) continue;
        bLock = IsSeekerLockOn(W);
        if (W.bUsingSights == bLock) continue;
        W.bUsingSights = bLock;
        // The server guides the rocket, so it needs the flag too; stock
        // ServerZoomIn would also zoom the camera and play sight dialog.
        RequestNetworkSeekerSights(W, W.bUsingSights);
    }
}

// Return 1/2 for an applied scope's original false/true flag, 0 if unavailable.
// Script owns this packed bool layout; native never guesses its storage mask.
simulated function int ApplyBallisticSights(KFWeapon W, int Policy)
{
    local int Saved;
    if (NativeHandlingEnabled != 1 || W == None || W.bDeleteMe || Human == None
        || W.Instigator != Human || Policy < 0 || Policy > 1) return 0;
    Saved = 1 + int(W.bUsingSights);
    if (IsSeekerLockOn(W)) Policy = 1;
    W.bUsingSights = Policy == 1;
    ++NativeHandlingScopes;
    return Saved;
}

simulated function RestoreBallisticSights(KFWeapon W, int Saved)
{
    if (W == None || Saved < 1 || Saved > 2) { NativeHandlingFault = 1; return; }
    W.bUsingSights = Saved == 2;
    ++NativeHandlingRestores;
}

// KFProjectile.Init adds TossZ to the spawned velocity's world Z AFTER the aim
// direction is applied, so a stock grenade launcher leaves 150 over 4000, or
// 2.15 degrees, above the bore, and with GravityScale 0.5 it does not cross
// back down through that line until roughly 32 metres. A flat screen hides the
// offset inside crosshair convergence; a tracked beam marks the literal bore,
// so the whole shot reads as missing high. Take the toss back off the one
// projectile this shot just made: nothing global is touched, every pellet of a
// multi-shot spawn is handled on its own call, and nothing needs undoing.
//
// The projectile keeps its gravity. A grenade still falls, it just starts along
// the beam instead of above it.
//
// Thrown grenades keep their toss: the hand throws them, no beam claims where
// they go, and the arc is the weapon.
simulated function bool ClearProjectileToss(KFWeapon W, KFProjectile P)
{
    if (NativeHandlingEnabled != 1 || W == None || W.bDeleteMe || P == None || P.bDeleteMe
        || Human == None || W.Instigator != Human || P.Owner != W
        || W.CurrentFireMode == class'KFWeapon'.const.GRENADE_FIREMODE
        || P.TossZ == 0) return false;
    P.Velocity.Z -= P.TossZ;
    ++NativeTossSuppressions;
    return true;
}

// Item 16: B&S weapon handles let the hand slide along them (slide dampers
// 20-300). On two-handed physical melee weapons the support hand slides along
// the shaft axis (root to head centre) from SupportSlideMinGap above the
// primary grip to SupportSlideHeadGap short of the head. Out: the world axis
// and the travel range relative to the authored support grip.
simulated function bool SupportSlideRange(KFWeapon W, out vector AxisWorld, out float MinSlide, out float MaxSlide)
{
    local VRHandsBridge Root;
    local vector Axis, Base;
    local quat RootQ, Q;
    local name RootBone;
    local float Head, Primary, Support;
    Root = RootBridge != None ? RootBridge : self;
    if ((Root.ExperimentalInteractionsEnabled() && Root.bLegacyMeleeSlidingGrip) || W == None || W.MySkelMesh == None || ActiveProfile < 0
        || !WeaponProfiles[ActiveProfile].bPhysicalMelee || WeaponProfiles[ActiveProfile].bFirearm
        || WeaponProfiles[ActiveProfile].bPhysicalDualGauntlets || WeaponProfiles[ActiveProfile].bOneHanded
        || !MeleeSlideAllowed(W) || !GetSupportGripWorld(W, Base, Q)) return false;
    if (!MeleeSlideFrame(W, Axis, Head)) return false;
    RootBone = WeaponProfiles[ActiveProfile].RootBone;
    RootQ = W.MySkelMesh.GetBoneQuaternion(RootBone);
    Support = QuatRotateVector(QuatInvert(RootQ), Base - W.MySkelMesh.GetBoneLocation(RootBone)) dot Axis;
    Primary = PrimaryGrip dot Axis;
    MinSlide = FMin(Primary + SupportSlideMinGap - Support, 0);
    MaxSlide = FMax(Head - SupportSlideHeadGap - Support, 0);
    if (MaxSlide - MinSlide < 4) return false;
    AxisWorld = QuatRotateVector(RootQ, Axis);
    return true;
}

// Q10: the weapon hand slides along the shaft while the support hand holds it
// still (not during a swing or guard). The weapon then sits on the tracked
// weapon hand at its new grip point. Range: from SlideSnap behind the stock
// grip to SupportSlideMinGap short of the support hand and the head.
static simulated function bool ReverseGripWeapon(KFWeapon W)
{
    return KFWeap_Edged_Knife(W) != None || KFWeap_Edged_Katana(W) != None;
}

simulated function vector ReversedGripPoint(vector G)
{
    if (ReversePhase == 0) return G;
    return ReversePivot + QuatRotateVector(QuatInvert(ReverseQ), G - ReversePivot);
}

simulated function quat ReversedGripRotation(quat Q)
{
    if (ReversePhase == 0) return Q;
    return QuatProduct(QuatInvert(ReverseQ), Q);
}

simulated function bool ReverseTurning()
{
    return ReversePhase == 1 || ReversePhase == 3;
}

// Degrees along a stock-sampled turn, ReverseFrameTime per sample.
simulated function float ReverseCurve(array<float> Curve, float Clock, float FrameTime, out byte bDone)
{
    local float F;
    local int I;
    F = Clock / FMax(FrameTime, 0.001);
    I = int(F);
    bDone = 0;
    if (I >= Curve.Length - 1) { bDone = 1; return Curve[Curve.Length - 1]; }
    return Lerp(Curve[I], Curve[I + 1], F - I);
}

// The stock twirl frame the primary hand's fingers take while a knife turns
// (open fingers as it spins), or -1 for the held Idle fist.
simulated function int ReverseFingerFrame(KFWeapon W)
{
    local int F;
    if (KFWeap_Edged_Knife(W) == None || !ReverseTurning()) return -1;
    F = int(ReverseClock / FMax(ReverseFrameTime, 0.001));
    // Turning in: stock frames 33-38, closing on the reversed fist at 39.
    // Turning back: frames 40-45 from the reversed fist.
    if (ReversePhase == 1) return F < 6 ? 33 + F : -1;
    return (F >= 1 && F < 7) ? 39 + F : -1;
}

simulated function UpdateReverseGrip(KFWeapon W)
{
    local bool bHeld, bBusy, bTwoHand;
    local float Delta, Target;
    local byte bDone;
    local vector Axis;
    local VRHandsBridge B;
    Delta = ReverseLastTime > 0 ? FClamp(WorldInfo.RealTimeSeconds - ReverseLastTime, 0, 0.1) : 0.0;
    ReverseLastTime = WorldInfo.RealTimeSeconds;
    if (!ReverseGripWeapon(W) || ActiveProfile < 0 || !WeaponProfiles[ActiveProfile].bPhysicalMelee
        || WeaponProfiles[ActiveProfile].bFirearm || WeaponHand < 0 || WeaponHand > 1)
    {
        ReversePhase = 0; ReverseAngle = 0; ReverseClock = 0; ReversePivotAlpha = 0;
        return;
    }
    bHeld = (PresentedItem == None || PresentedItem.PrimaryHand == WeaponHand)
        && (NativeValidMask & (1 << WeaponHand)) != 0 && (NativeTriggerMask & (1 << WeaponHand)) != 0;
    // Never turn mid-stroke: the hit zones would jump. A flip waits for the
    // stroke to end, and so does the turn back.
    bBusy = PhysicalMelee != None && PhysicalMelee.bSwing;
    B = RootBridge != None ? RootBridge : self;
    switch (ReversePhase)
    {
    case 0:
        if (bHeld && !bBusy) { ReversePhase = 1; ReverseClock = 0; }
        break;
    case 1:
        ReverseClock += Delta;
        ReverseAngle = KFWeap_Edged_Katana(W) != None ? ReverseCurve(KatanaInDegrees, ReverseClock, KatanaFrameTime, bDone)
            : ReverseCurve(ReverseInDegrees, ReverseClock, ReverseFrameTime, bDone);
        if (bDone != 0) { ReversePhase = 2; ReverseAngle = 180; B.QueueHandHaptic(1 << WeaponHand, 0.3, 0.02); }
        break;
    case 2:
        if (!bHeld && !bBusy) { ReversePhase = 3; ReverseClock = 0; }
        break;
    case 3:
        ReverseClock += Delta;
        ReverseAngle = KFWeap_Edged_Katana(W) != None ? ReverseCurve(KatanaOutDegrees, ReverseClock, KatanaFrameTime, bDone)
            : ReverseCurve(ReverseOutDegrees, ReverseClock, ReverseFrameTime, bDone);
        if (bDone != 0) { ReversePhase = 0; ReverseAngle = 0; B.QueueHandHaptic(1 << WeaponHand, 0.3, 0.02); }
        break;
    }
    if (KFWeap_Edged_Knife(W) != None)
    {
        Axis = KnifeReverseAxis;
        ReversePivot = KnifeReversePivot;
    }
    else
    {
        // The Katana turns round its primary hand; held in both hands, round
        // the middle of the two grips so both stay on the handle.
        bTwoHand = Hands[1 - WeaponHand].SupportOwner == WeaponHand;
        Target = bTwoHand ? 1 : 0;
        ReversePivotAlpha += (Target - ReversePivotAlpha) * FClamp(1 - Exp(-12 * Delta), 0, 1);
        if (Abs(ReversePivotAlpha - Target) < 0.01) ReversePivotAlpha = Target;
        Axis = KatanaReverseAxis;
        ReversePivot = vect(0,0,1) * Lerp(PrimaryGrip.Z, (PrimaryGrip.Z + SupportGrip.Z) * 0.5, ReversePivotAlpha);
    }
    ReverseQ = QuatFromAxisAndAngle(Normal(Axis), ReverseAngle * Pi / 180.0);
}

// Re-seat a bound hand for the reverse grip: the hand keeps its place on the
// tracked wrist while the weapon turns beneath it.
simulated function ApplyReverseAttachment(KFWeapon W, int I)
{
    local vector Rel;
    local rotator Rot;
    if (AttachedHands[I] == None || ActiveProfile < 0 || AttachedHandBones[I] != WeaponProfiles[ActiveProfile].RootBone) return;
    if (ReversePhase == 0)
    {
        if (bReverseAttached[I] == 0) return;
        bReverseAttached[I] = 0;
        Rel = AttachedRelative[I];
        Rot = AttachedRotation[I];
    }
    else
    {
        Rel = ReversedGripPoint(AttachedRelative[I]);
        Rot = QuatToRotator(ReversedGripRotation(QuatFromRotator(AttachedRotation[I])));
        if (bReverseAttached[I] != 0 && VSizeSq(Rel - AppliedReverseRel[I]) < 0.0001 && Rot == AppliedReverseRot[I]) return;
        bReverseAttached[I] = 1;
        AppliedReverseRel[I] = Rel;
        AppliedReverseRot[I] = Rot;
    }
    AttachedHands[I].DetachFromAny();
    W.MySkelMesh.AttachComponent(AttachedHands[I], AttachedHandBones[I], Rel, Rot);
}

simulated function UpdatePrimarySlide(KFWeapon W, float Delta)
{
    local vector Axis, LocalAxis, Move[2], Body, BodyAxis;
    local quat InverseBody, RootQ;
    local float MinSlide, MaxSlide, Along, Limit, Head, BaseAlong, Far;
    local int S, I;
    if (W == None || W.MySkelMesh == None || ActiveProfile < 0 || ActiveProfile >= WeaponProfiles.Length || !bCalibrated
        || !WeaponProfiles[ActiveProfile].bPhysicalMelee || WeaponProfiles[ActiveProfile].bFirearm)
    {
        bPrimarySlideSeeded = false;
        return;
    }
    if (!MeleeSlideFrame(W, LocalAxis, Far)) { bPrimarySlideSeeded = false; return; }
    S = -1;
    for (I = 0; I < 2; ++I) if (I != WeaponHand && Hands[I].SupportOwner == WeaponHand) S = I;
    InverseBody = QuatInvert(QuatFromRotator(BodyRotation));
    Body = Human != None ? Human.Location : vect(0,0,0);
    for (I = 0; I < 2; ++I)
    {
        Move[I] = QuatRotateVector(InverseBody, Hands[I].Position - Body) - PrimarySlideLast[I];
        PrimarySlideLast[I] = QuatRotateVector(InverseBody, Hands[I].Position - Body);
    }
    // Slide only with the support hand on the shaft, never during a swing,
    // and only deliberately: the support hand still, the weapon hand
    // moving along the shaft more than across it.
    if (S >= 0 && bPrimarySlideSeeded && Delta > 0 && SupportSlideRange(W, Axis, MinSlide, MaxSlide)
        && (PhysicalMelee == None || !PhysicalMelee.bSwing))
    {
        BodyAxis = QuatRotateVector(InverseBody, Axis);
        Along = Move[WeaponHand] dot BodyAxis;
        if (VSize(Move[S]) / Delta <= PrimarySlideStill && Abs(Along) / Delta >= PrimarySlideMove
            && Abs(Along) >= VSize(Move[WeaponHand] - BodyAxis * Along))
        {
            RootQ = W.MySkelMesh.GetBoneQuaternion(WeaponProfiles[ActiveProfile].RootBone);
            BaseAlong = SlideBasePrimaryGrip dot LocalAxis;
            // Up to SupportSlideMinGap short of the support hand and the head.
            Limit = (QuatRotateVector(QuatInvert(RootQ), Hands[S].Position
                - W.MySkelMesh.GetBoneLocation(WeaponProfiles[ActiveProfile].RootBone)) dot LocalAxis)
                - BaseAlong - SupportSlideMinGap;
            Head = Far - SupportSlideMinGap - BaseAlong;
            PrimarySlide = FClamp(PrimarySlide + Along, -SlideSnap, FMax(FMin(Limit, Head), 0));
            // Settle into the stock grip when close to it.
            if (Abs(PrimarySlide) <= SlideSnap * 0.5) PrimarySlide = 0;
        }
    }
    bPrimarySlideSeeded = true;
    // The base is whatever grip the presenter chose for this hand role (a
    // right hand on the Fire Axe holds the mirrored left-hand grip): take it
    // fresh whenever something other than the slide set PrimaryGrip.
    if (VSizeSq(PrimaryGrip - PrimarySlideWritten) > 0.0001) SlideBasePrimaryGrip = PrimaryGrip;
    if (!MeleeSlideAllowed(W) && PrimarySlide == 0) { PrimarySlideWritten = PrimaryGrip; return; }
    PrimaryGrip = SlideBasePrimaryGrip + LocalAxis * PrimarySlide;
    PrimarySlideWritten = PrimaryGrip;
}

// Plan Q10: the weapons whose stock attack animations slide a hand along the
// haft (docs/re/MELEE_WEAPON_ZONES_AND_GRIPS.md, sliding grip). The Katana,
// Ion Thruster and Chain Bat keep fixed hands; one-handers never slide. The
// Scythe slides only unfolded (melee spec M26): folded, its blade lies along
// the snath with the tip below the support hand.
static simulated function bool MeleeSlideAllowed(KFWeapon W)
{
    return KFWeap_Edged_FireAxe(W) != None || KFWeap_Blunt_Pulverizer(W) != None
        || KFWeap_Blunt_MedicBat(W) != None || KFWeap_Blunt_Crovel(W) != None
        || KFWeap_Edged_AbominationAxe(W) != None || KFWeap_Edged_Zweihander(W) != None
        || (class'VRScytheFold'.static.Is(W) && class'VRScytheFold'.static.Unfold(W) >= 0.99);
}

// The held melee head in the root frame: the profile's, carried onto the
// Scythe's blade as shown, folded or unfolded (melee spec M26).
simulated function MeleeHeadEnds(KFWeapon W, out vector HeadStart, out vector HeadEnd)
{
    local float U;
    HeadStart = WeaponProfiles[ActiveProfile].MeleeHeadStart;
    HeadEnd = WeaponProfiles[ActiveProfile].MeleeHeadEnd;
    if (!class'VRScytheFold'.static.Is(W)) return;
    U = class'VRScytheFold'.static.Unfold(W);
    HeadStart = class'VRScytheFold'.static.FoldPoint(HeadStart, U);
    HeadEnd = class'VRScytheFold'.static.FoldPoint(HeadEnd, U);
}

// The shaft a hand slides along, in the root frame, and how far along it a
// hand may go: from the grip toward the head on hafted weapons. The Scythe's
// support hand sits below the weapon hand on a snath along Z, so its axis
// runs down to the butt (stock takes the lower hand to -45 in the guard and
// up to -10.5 in swings).
simulated function bool MeleeSlideFrame(KFWeapon W, out vector LocalAxis, out float Far)
{
    local vector HeadStart, HeadEnd, HeadCenter;
    if (class'VRScytheFold'.static.Is(W))
    {
        LocalAxis = vect(0,0,-1);
        Far = ScytheSlideFar;
        return true;
    }
    MeleeHeadEnds(W, HeadStart, HeadEnd);
    HeadCenter = (HeadStart + HeadEnd) * 0.5;
    if (VSizeSq(HeadCenter) < 100) return false;
    LocalAxis = Normal(HeadCenter);
    Far = FMin(HeadStart dot LocalAxis, HeadEnd dot LocalAxis) - WeaponProfiles[ActiveProfile].MeleeRadius;
    return true;
}

// Melee spec M26: X/A on a hand holding the Scythe folds or unfolds it
// (VRScytheFold), with a detent pulse on that hand. The authority applies the
// mode and publishes it; a network client asks its server to.
simulated function bool ToggleScytheFold(KFWeapon W, int Hand)
{
    local VRHandsBridge Root;
    local KFWeap_Edged_Scythe S;
    Root = RootBridge != None ? RootBridge : self;
    S = KFWeap_Edged_Scythe(W);
    // The settled blade's turn from the bind pose as the mesh shows it (stock
    // idle_folded 140 degrees, idle_unfolded 45), which the rails assume.
    if (S != None && S.MySkelMesh != None)
        `log("KF2VR_SCYTHE blade unfold=" $ int(class'VRScytheFold'.static.Unfold(S)) @ "fold_deg=" $ int(2 * Acos(FMin(Abs(
            QuatProduct(QuatInvert(S.MySkelMesh.GetBoneQuaternion('RW_Weapon')),
            S.MySkelMesh.GetBoneQuaternion('RW_Fold')).W), 1)) * 180 / Pi));
    if (S == None || !class'VRScytheFold'.static.Toggle(S)) return false;
    if (Hand >= 0 && Hand <= 1) Root.QueueHandHaptic(1 << Hand, 0.5, 0.04);
    if (!Root.RequestNetworkScytheFold(S, S.bIsFolded)) class'VRScytheFold'.static.ApplyAuthority(S, S.bIsFolded);
    `log("KF2VR_SCYTHE fold=" $ (S.bIsFolded ? "folded" : "unfolded") @ "hand=" $ Hand
        @ "damage=" $ int(S.InstantHitDamage[0]) $ "/" $ int(S.InstantHitDamage[5]) @ "netmode=" $ WorldInfo.NetMode);
    return true;
}

// Heavy-swing threshold scale from hand spacing: x1.1 choked up, x0.9 at the
// widest grip. 1 when the support hand is not sliding.
simulated function float SupportSpacingScale()
{
    local vector Axis;
    local float MinSlide, MaxSlide;
    local int I;
    for (I = 0; I < 2; ++I)
        if (Hands[I].SupportOwner == WeaponHand && I != WeaponHand
            && SupportSlideRange(ActiveWeapon, Axis, MinSlide, MaxSlide))
            return Lerp(1.1, 0.9, FClamp((SupportSlide[I] - MinSlide) / (MaxSlide - MinSlide), 0, 1));
    return 1.0;
}

// Follow the tracked support hand along the shaft, eased like a slide damper,
// and move the bound hand with it. Returns the world grip point.
simulated function vector SlideSupportHand(KFWeapon W, int I, vector Base, float Delta)
{
    local vector Axis;
    local float MinSlide, MaxSlide, Want;
    local quat BoneQ;
    if (!SupportSlideRange(W, Axis, MinSlide, MaxSlide)) { SupportSlide[I] = 0; return Base; }
    Want = FClamp((Hands[I].Position - Base) dot Axis, MinSlide, MaxSlide);
    // Settle into the stock grip when the hand is close to it.
    if (Abs(Want) <= SlideSnap) Want = 0;
    SupportSlide[I] += (Want - SupportSlide[I]) * FClamp(1 - Exp(-SupportSlideRate * FMax(Delta, 0)), 0, 1);
    if (AttachedHands[I] != None && Abs(SupportSlide[I] - AttachedSlide[I]) > 0.05)
    {
        AttachedSlide[I] = SupportSlide[I];
        BoneQ = W.MySkelMesh.GetBoneQuaternion(WeaponProfiles[ActiveProfile].SupportBone);
        AttachedHands[I].DetachFromAny();
        W.MySkelMesh.AttachComponent(AttachedHands[I], WeaponProfiles[ActiveProfile].SupportBone,
            AttachedRelative[I] + QuatRotateVector(QuatInvert(BoneQ), Axis * SupportSlide[I]), AttachedRotation[I]);
    }
    return Base + Axis * SupportSlide[I];
}

// Acquisition, release and the bound hand use one attachment-frame contact.
// Presenters may resolve a contact on an animated part without moving the gun.
simulated function bool GetSupportGripContact(KFWeapon W, out name SupportBone,
    out vector GripPosition, out quat GripRotation, optional out byte RetargetedContact)
{
    RetargetedContact = 0;
    if (W == None || W != ActiveWeapon || !bCalibrated || ActiveProfile < 0 || W.MySkelMesh == None)
        return false;
    SupportBone = WeaponProfiles[ActiveProfile].SupportBone;
    if (SupportBone == '') return false;
    GripPosition = SupportGripOffset;
    GripRotation = SupportGripRotation;
    return true;
}

simulated function bool GetSupportGripWorld(KFWeapon W, out vector GripPosition, out quat GripRotation)
{
    local name SupportBone;
    local quat SupportQ;
    if (!GetSupportGripContact(W, SupportBone, GripPosition, GripRotation)) return false;
    if (ReversePhase != 0 && ActiveProfile >= 0 && SupportBone == WeaponProfiles[ActiveProfile].RootBone)
    {
        GripPosition = ReversedGripPoint(GripPosition);
        GripRotation = ReversedGripRotation(GripRotation);
    }
    SupportQ = W.MySkelMesh.GetBoneQuaternion(SupportBone);
    GripPosition = W.MySkelMesh.GetBoneLocation(SupportBone) + QuatRotateVector(SupportQ, GripPosition);
    GripRotation = QuatProduct(SupportQ, GripRotation);
    return true;
}

// The authored hand whose stock grip the primary hand holds.
simulated function int PrimaryContactSourceHand()
{
    return AuthoredPrimaryIndex();
}

// The stock clip and time the bound support hand's fingers are frozen at.
// Presenters with a second sampled contact (the FAMAS pump) name its own.
simulated function SupportPoseSample(out name Clip, out float Time)
{
    Clip = WeaponProfiles[ActiveProfile].IdleAnimation;
    Time = 0;
}

simulated function UpdateSupportHandAttachment(KFWeapon W, int Hand)
{
    local name Bone, PoseClip;
    local vector Position;
    local quat Q;
    local byte RetargetedContact;
    local float PoseTime;
    if (GetSupportGripContact(W, Bone, Position, Q, RetargetedContact))
    {
        SupportPoseSample(PoseClip, PoseTime);
        UpdateHandAttachment(W, Hand, Bone, Position, Q, RetargetedContact != 0, PoseClip, PoseTime);
    }
}

simulated function rotator ControllerAimRotation(rotator RawAim, KFWeapon W)
{
    local rotator Correction;
    if (!bUseQuest2GripProfile || !UsesFirearmProfile(W))
        return RawAim;
    // SteamVR Quest 2 aim already contributes -39.4 degrees relative to the
    // legacy raw pose. The user's KF1 firearm setting is -48: residual -8.6.
    // Postmultiply around the controller's local right axis, preserving roll.
    Correction.Pitch = int(FClamp(FirearmAimPitchDegrees, -80, 80) * 65536.0 / 360.0);
    Correction.Yaw = int(FClamp(FirearmAimYawDegrees, -80, 80) * 65536.0 / 360.0);
    Correction.Roll = int(FClamp(FirearmAimRollDegrees, -80, 80) * 65536.0 / 360.0);
    return QuatToRotator(QuatProduct(QuatFromRotator(RawAim), QuatFromRotator(Correction)));
}

// The knife turned forward (KnifeTiltDegrees) about the controller's own right
// axis. The blade's contact points are read from this mesh, so the edge that
// cuts tilts with the model. Other melee keeps its authored angle for now.
simulated function rotator MeleeTiltRotation(rotator RawAim, KFWeapon W)
{
    local rotator Correction;
    local float Tilt;
    Tilt = RootBridge != None ? RootBridge.KnifeTiltDegrees : KnifeTiltDegrees;
    if (W == None || !W.IsA('KFWeap_Edged_Knife') || Tilt ~= 0.0) return RawAim;
    // A positive pitch lifts the controller's forward axis and swings its up
    // axis (the blade) back, so forward is the negative pitch.
    Correction.Pitch = int(-FClamp(Tilt, -90, 90) * 65536.0 / 360.0);
    return QuatToRotator(QuatProduct(QuatFromRotator(RawAim), QuatFromRotator(Correction)));
}

simulated function MaterialInterface GetFloatingHandsMaterial()
{
    if (BakedHandsMaterial == None)
        BakedHandsMaterial = class'VRHUDPanel'.static.CreateHorzineMaterial(self, "VRHorzineHands");
    if (BakedHandsMaterial != None) return BakedHandsMaterial;
    return FloatingHandsMaterial;
}

simulated function InitializeFreeHands()
{
    local int I;
    local AnimTree Template;
    local AnimNodeSequence Seq;
    local SkelControlSingleBone Wrist;
    local SkelControl_TwistBone Twist1, Twist2;
    local AnimTree.SkelControlListHead Link, TwistLink1, TwistLink2;
    local name TwistBone1, TwistBone2;
    if (Human == None || (Arms == Human.ArmsMesh && ArmsTree != None)) return;
    RestoreFreeHandsOccluder();
    Arms = Human.ArmsMesh;
    if (Arms == None) return;
    OriginalFreeHandsOccluderMesh = Arms;
    bOriginalFreeHandsOccluder = Arms.bUseAsOccluder;
    OriginalFreeHandsBoundsAsset = Arms.PhysicsAsset;
    bOriginalFreeHandsFixedBounds = Arms.bComponentUseFixedSkelBounds;
    bOriginalFreeHandsParentBounds = Arms.bUseBoundsFromParentAnimComponent;
    bOriginalFreeHandsPhysicsInstance = Arms.bHasPhysicsAssetInstance;
    // These near-face tracked meshes must not contribute world query depth.
    Arms.bUseAsOccluder = false;
    // The free hands move by their wrist bones inside a component anchored to
    // the torso. KF2's velocity pass, which DLSS reads as object motion, knows
    // a skinned mesh's bones only with per-bone motion on; the stock arms have
    // it off, so the hands reported the torso's motion instead of their own
    // (found under #10; the effect on DLSS still needs headset frames). Read
    // when the mesh is attached, so set before the reattach below.
    bOriginalFreeHandsBoneMotion = Arms.bPerBoneMotionBlur;
    Arms.bPerBoneMotionBlur = true;
    if (Arms.SkeletalMesh != FloatingHandsMesh) Arms.SetSkeletalMesh(FloatingHandsMesh);
    class'VRHandBounds'.static.Apply(Arms);
    Arms.SetMaterial(0, GetFloatingHandsMaterial());
    // Empty hands have their own relaxed pose. Authored weapon finger poses
    // live only on the separate bound-hand components below.
    Arms.DetachFromAny();
    Arms.SetParentAnimComponent(None);
    Arms.bTransformFromAnimParent = 0;
    Arms.AnimSets.Length = 0;
    Arms.UpdateAnimations();
    Arms.SetFOV(0);
    Arms.bIgnoreControllersWhenNotRendered = false;
    SetOwner(Human);
    AttachComponent(Arms);
    Template = new(self) class'AnimTree';
    Seq = new(Template) class'AnimNodeSequence';
    Seq.NodeName = 'VRFreeHandReference';
    Seq.bNoNotifies = true;
    Seq.bPlaying = false;
    Template.Children[0].Anim = Seq;
    Template.Children[0].Weight = 1;
    for (I = 0; I < 2; ++I)
    {
        Wrist = new(Template) class'SkelControlSingleBone';
        Wrist.ControlName = I == 0 ? 'VRLeftWrist' : 'VRRightWrist';
        Wrist.ControlStrength = 0;
        Wrist.StrengthTarget = 0;
        Wrist.bApplyRotation = true;
        Wrist.bAddRotation = false;
        Wrist.BoneRotationSpace = BCS_WorldSpace;
        Wrist.bApplyTranslation = true;
        Wrist.bAddTranslation = false;
        Wrist.BoneTranslationSpace = BCS_WorldSpace;
        Wrist.bIgnoreWhenNotRendered = false;
        Link.BoneName = HandBone(I);
        Link.ControlHead = Wrist;
        Template.SkelControlLists.AddItem(Link);

        TwistBone1 = I == 0 ? 'LeftForeArmTwist1_1stP' : 'RightForeArmTwist1_1stP';
        if (Arms.MatchRefBone(TwistBone1) >= 0)
        {
            Twist1 = new(Template) class'SkelControl_TwistBone';
            Twist1.ControlName = I == 0 ? 'VRLeftForeArmTwist1' : 'VRRightForeArmTwist1';
            Twist1.ControlStrength = 1.0;
            Twist1.StrengthTarget = 1.0;
            Twist1.SourceBoneName = HandBone(I);
            Twist1.TwistAngleScale = -0.5;
            Twist1.bIgnoreWhenNotRendered = false;
            TwistLink1.BoneName = TwistBone1;
            TwistLink1.ControlHead = Twist1;
            Template.SkelControlLists.AddItem(TwistLink1);
        }

        TwistBone2 = I == 0 ? 'LeftForeArmTwist2_1stP' : 'RightForeArmTwist2_1stP';
        if (Arms.MatchRefBone(TwistBone2) >= 0)
        {
            Twist2 = new(Template) class'SkelControl_TwistBone';
            Twist2.ControlName = I == 0 ? 'VRLeftForeArmTwist2' : 'VRRightForeArmTwist2';
            Twist2.ControlStrength = 1.0;
            Twist2.StrengthTarget = 1.0;
            Twist2.SourceBoneName = HandBone(I);
            Twist2.TwistAngleScale = -0.25;
            Twist2.bIgnoreWhenNotRendered = false;
            TwistLink2.BoneName = TwistBone2;
            TwistLink2.ControlHead = Twist2;
            Template.SkelControlLists.AddItem(TwistLink2);
        }
    }
    if (FreeHandPose == None) FreeHandPose = new(self) class'VRFreeHandPose';
    FreeHandPose.BuildControls(Template);
    Arms.SetAnimTreeTemplate(Template);
    ArmsTree = AnimTree(Arms.Animations);
    IdlePose = AnimNodeSequence(Arms.FindAnimNode('VRFreeHandReference'));
    WristIK[0] = SkelControlSingleBone(Arms.FindSkelControl('VRLeftWrist'));
    WristIK[1] = SkelControlSingleBone(Arms.FindSkelControl('VRRightWrist'));
    Arms.ForceUpdate(false);
    if (!FreeHandPose.Bind(self)) `log("KF2VR_HANDS free-pose-unavailable reason=reference-rig");
    for (I = 0; I < 2; ++I)
        if (WristIK[I] != None) { WristIK[I].ControlStrength = 1; WristIK[I].StrengthTarget = 1; }
}

// Stock content loading marks project weapons (KF2VRSource/KF2VREngineer
// meshes) loaded without assigning their first-person mesh:
// observed loaded=True mesh=None for both Source weapons. Resolve the named
// assets once, as the starter asset guard already does, before calibration.
simulated function ResolveFirstPersonContent(KFWeapon W)
{
    local SkeletalMesh Asset;
    local AnimSet Anims;
    local int I;
    if (!W.WeaponContentLoaded || W.MySkelMesh == None || W.MySkelMesh.SkeletalMesh != None
        || W.FirstPersonMeshName == "") return;
    Asset = SkeletalMesh(DynamicLoadObject(W.FirstPersonMeshName, class'SkeletalMesh', true));
    if (Asset == None) return;
    W.MySkelMesh.SetSkeletalMesh(Asset);
    if (W.MySkelMesh.AnimSets.Length == 0)
    {
        for (I = 0; I < W.FirstPersonAnimSetNames.Length; ++I)
        {
            Anims = AnimSet(DynamicLoadObject(W.FirstPersonAnimSetNames[I], class'AnimSet', true));
            if (Anims != None) W.MySkelMesh.AnimSets.AddItem(Anims);
        }
        W.MySkelMesh.UpdateAnimations();
    }
    `log("KF2VR_HANDS content-resolved weapon=" $ W.Class @ "mesh=" $ Asset @ "animSets=" $ W.MySkelMesh.AnimSets.Length);
}

// Wrist equipment uses the root neutral hand rig, so streamed readiness can
// recover without inventing a firearm grip pose on its equipment-only bones.
simulated function CalibrateWristEquipment()
{
    local int I;
    if (RootBridge!=None) FreeHandPose=RootBridge.FreeHandPose;
    else InitializeFreeHands();
    for (I=0; I<2; ++I)
    {
        GripInWeapon[I]=vect(0,0,0);
        GripRotationInWeapon[I]=QuatFromRotator(rot(0,0,0));
        SupportGripRotationInWeapon[I]=QuatFromRotator(rot(0,0,0));
    }
    bCalibrated=(Deadbolt!=None || Ripcord!=None) && FreeHandPose!=None && FreeHandPose.bReady;
}

simulated function ConfigureWeapon(KFWeapon W)
{
    local int I;

    if (W != None) ResolveFirstPersonContent(W);
    // Stock content streams in after GivenTo; a weapon that is not yet loaded
    // has no final skeleton and stock AttachWeaponTo also defers it. Present
    // no item until the mesh exists, instead of permanently rejecting its rig.
    if (W != None && (!W.WeaponContentLoaded || W.MySkelMesh == None || W.MySkelMesh.SkeletalMesh == None))
    {
        if (LoggedContentPendingWeapon != W)
        {
            LoggedContentPendingWeapon = W;
            `log("KF2VR_HANDS content-pending weapon=" $ W.Class @ "loaded=" $ W.WeaponContentLoaded
                @ "component=" $ W.MySkelMesh @ "mesh=" $ (W.MySkelMesh != None ? string(W.MySkelMesh.SkeletalMesh) : "None")
                @ "state=" $ W.GetStateName());
        }
        W = None;
    }
    if (W == ActiveWeapon)
    {
        if (!bCalibrated && W!=None && ActiveProfile>=0
            && WeaponProfiles[ActiveProfile].bWristEquipment) CalibrateWristEquipment();
        return;
    }
    if (VRTrackedWeapon(ActiveWeapon) != None) VRTrackedWeapon(ActiveWeapon).CancelTrackedInput();
    // A deliberate two-hand hold survives an inventory transition. Keep the
    // intent through a transient None weapon, but require both physical grips
    // and tracked inputs to remain held until the next foregrip is ready.
    if (ActiveProfile >= 0 && ActiveWeapon != None
        && WeaponProfiles[ActiveProfile].SupportBone != ''
        && Hands[1 - WeaponHand].SupportOwner == WeaponHand)
        bCarrySupportGrip = true;
    if ((NativeGripMask & 3) != 3 || (NativeGripActiveMask & 3) != 3 || (NativeValidMask & 3) != 3)
        bCarrySupportGrip = false;
    ClearHandAttachments();
    HideWeaponLaser();
    bWasTwoHandedAim = false;
    bTwoHandReleaseSmoothing = false;
    SupportAimReference = vect(0,0,0);
    RecoilKick = 0.0;
    RecoilKickPeak = 0.0;
    LastKickShotCount = -1;
    if (GripPoseMesh != None) { GripPoseMesh.DetachFromAny(); GripPoseMesh = None; }
    if (ActiveWeapon != None)
    {
        RestoreWeaponMotion();
        RestoreWeaponRendering();
        if (ActiveProfile >= 0 && ActiveWeapon.MySkelMesh != None)
            ActiveWeapon.MySkelMesh.bForceUpdateAttachmentsInTick = bOriginalForceAttachmentsInTick;
        ActiveWeapon.StopFire(0);
        ActiveWeapon.StopFire(1);
        ActiveWeapon.StopFire(2);
        class'VRBurstFireControl'.static.CancelAction(ActiveWeapon);
        class'VRFlamePresentation'.static.CancelAction(ActiveWeapon);
        if (ActiveWeapon.IsA('KFWeap_MeleeBase')) ActiveWeapon.StopFire(5);
        ActiveWeapon.SetIronSights(false);
        ActiveWeapon.RecoilViewRotationScale = OriginalViewRecoil;
        ActiveWeapon.SuppressRecoilViewRotationScale = OriginalSuppressionViewRecoil;
        if (KFWeap_Shotgun_DoubleBarrel(ActiveWeapon) != None)
            KFWeap_Shotgun_DoubleBarrel(ActiveWeapon).DoubleBarrelKickMomentum = OriginalDoubleBarrelKickMomentum;
    }
    for (I = 0; I < 2; ++I)
    {
        Hands[I].Item = None;
        Hands[I].SupportOwner = -1;
        Hands[I].bTrigger = false;
        Hands[I].bTriggerArmed = false;
    }
    ActiveWeapon = W;
    ActiveProfile = FindWeaponProfile(W);
    if (W != None && (ActiveProfile < 0 || WeaponProfiles[ActiveProfile].SupportBone == ''))
        bCarrySupportGrip = false;
    bCalibrated = false;
    bReadyPoseSettling = true;
    bSprintPoseSettling = false;
    bGripReferenceChecked = false;
    NativeWeaponReady = 0;
    if (W != None)
    {
        OriginalViewRecoil = W.RecoilViewRotationScale;
        OriginalSuppressionViewRecoil = W.SuppressRecoilViewRotationScale;
        if (KFWeap_Shotgun_DoubleBarrel(W) != None)
            OriginalDoubleBarrelKickMomentum = KFWeap_Shotgun_DoubleBarrel(W).DoubleBarrelKickMomentum;
    }
    if (ActiveProfile < 0 || W.MySkelMesh == None) return;
    if (W.MySkelMesh.MatchRefBone(WeaponProfiles[ActiveProfile].RootBone) < 0
        || (!WeaponProfiles[ActiveProfile].bWristEquipment
            && (W.MySkelMesh.MatchRefBone(HandBone(0)) < 0 || W.MySkelMesh.MatchRefBone(HandBone(1)) < 0))
        || (WeaponProfiles[ActiveProfile].SupportBone != ''
            && W.MySkelMesh.MatchRefBone(WeaponProfiles[ActiveProfile].SupportBone) < 0))
    {
        `log("KF2VR_HANDS profile-invalid weapon=" $ W.Class @ "reason=missing-grip-bone"
            @ "mesh=" $ W.MySkelMesh.SkeletalMesh @ "root=" $ W.MySkelMesh.MatchRefBone(WeaponProfiles[ActiveProfile].RootBone)
            @ "left=" $ W.MySkelMesh.MatchRefBone(HandBone(0)) @ "right=" $ W.MySkelMesh.MatchRefBone(HandBone(1))
            @ "support=" $ W.MySkelMesh.MatchRefBone(WeaponProfiles[ActiveProfile].SupportBone));
        ActiveProfile = -1;
        return;
    }
    ConfigureWeaponRendering(W);
    if (WeaponProfiles[ActiveProfile].bFirearm || W.IsA('KFWeap_MeleeBase'))
    {
        bOriginalAdditiveMoveAnim = W.bUseAdditiveMoveAnim;
        bOriginalWeaponTilt = W.bEnableTiltSkelControl;
        bWeaponMotionConfigured = true;
        EnforceWeaponMotion(W);
    }
    bOriginalForceAttachmentsInTick = W.MySkelMesh.bForceUpdateAttachmentsInTick;
    W.MySkelMesh.bForceUpdateAttachmentsInTick = true;
    // Recoil remains in the gun buffer; do not add its camera component to
    // tracked head orientation or the body's locomotion heading.
    W.RecoilViewRotationScale = 0;
    W.SuppressRecoilViewRotationScale = 0;
    if (KFWeap_Shotgun_DoubleBarrel(W) != None)
    {
        // The stock double shot launches the pawn backward. Keep this comfort
        // prototype stationary while preserving gun recoil, pellets and ammo.
        KFWeap_Shotgun_DoubleBarrel(W).DoubleBarrelKickMomentum = 0;
        `log("KF2VR_HANDS double-barrel kickMomentum=0 alt=RightGrip+RightTrigger");
    }
    Hands[WeaponHand].Item = W;
    if (RootBridge != None)
    {
        Arms = RootBridge.Arms;
        ArmsTree = RootBridge.ArmsTree;
        FreeHandPose = RootBridge.FreeHandPose;
        WristIK[0] = RootBridge.WristIK[0];
        WristIK[1] = RootBridge.WristIK[1];
    }
    else InitializeFreeHands();
    if (WeaponProfiles[ActiveProfile].bWristEquipment) CalibrateWristEquipment();
    else CalibrateGripPose(W);
    if (bCalibrated && WeaponProfiles[ActiveProfile].bPhysicalMelee)
    {
        PhysicalMelee = new(self) class'VRPhysicalMelee';
        PhysicalMelee.Initialize(self, W);
    }
    // A physically swung melee gun (Mosin, Eviscerator) already strikes with its
    // measured head; a second bash contact would double its hits.
    if (bCalibrated && !WeaponProfiles[ActiveProfile].bPhysicalMelee && !WeaponProfiles[ActiveProfile].bWristEquipment
        && (WeaponProfiles[ActiveProfile].bFirearm || (W != None && !W.IsA('KFWeap_MeleeBase'))))
    {
        PhysicalBash = new(self) class'VRPhysicalBash';
        PhysicalBash.Initialize(self, W);
    }
    if (bCalibrated && VRTrackedPresentation(W) != None) VRTrackedPresentation(W).ConfigureTrackedPresentation(self);
    if (bCalibrated && RiotShield != None && !RiotShield.Calibrate(GripPoseMesh, HandBone(0)))
        `log("KF2VR_RIOTSHIELD calibration-unavailable weapon=" $ W.Class);
    `log("KF2VR_HANDS configured weapon=" $ W.Class @ "arms=" $ Arms
        @ "directWrists=" $ (WristIK[0] != None && WristIK[1] != None));
    `log("KF2VR_HANDS style=floating mesh=" $ Arms.SkeletalMesh
        @ "material=" $ Arms.GetMaterial(0) @ "armSolvers=false");
    `log("KF2VR_HANDS controllerProfile=Quest2 weapon=" $ W.Class @ "enabled=" $ bUseQuest2GripProfile
        @ "firearmLocalPitch=" $ FirearmAimPitchDegrees
        @ "applied=" $ (bUseQuest2GripProfile && FirearmAimPitchDegrees != 0
            && UsesFirearmProfile(W)));
}

// Actual item identity is explicit so the dual-wield dispatcher can resolve
// this same capability for either hand when its ownership refactor lands.
simulated function ResolveRPGBackBlast(KFWeap_RocketLauncher_RPG7 W)
{
    NativeBackBlastReady = int(class'VRLauncherSupport'.static.ResolveBackBlast(
        self, W, NativeBackBlastLocation, NativeBackBlastRotation));
}

simulated function UpdateSpatialHUD()
{
    HudWeaponMask = int(GetHUDWeapon(0) != None) | (int(GetHUDWeapon(1) != None) << 1);
    if (SpatialHUD == None) return;
    SpatialHUD.UpdateDisplay();
}

// Called only after native pose fields are published. Ordinary script Tick
// cannot renew the tracking receipt by repeatedly placing an old HUD pose.
simulated function RecordHUDSample()
{
    HudTrackingTime = WorldInfo.RealTimeSeconds;
}

// HUD ownership follows actual held objects. Supporting the other hand's gun
// is not a second weapon, and stock paired-pistol ammo is never split in half.
// Future dual-wield gameplay supplies distinct Hands[I].Item instances here.
simulated function KFWeapon GetHUDWeapon(int HandIndex)
{
    if (WeaponHand < 0 || WeaponHand > 1 || HandIndex < 0 || HandIndex > 1 || Hands[HandIndex].SupportOwner >= 0) return None;
    if (Hands[HandIndex].Item == None || Hands[HandIndex].Item.bDeleteMe) return None;
    if (HandIndex != WeaponHand && Hands[HandIndex].Item == Hands[WeaponHand].Item) return None;
    return Hands[HandIndex].Item;
}

simulated function SuspendSpatialHUD()
{
    if (SpatialHUD != None) SpatialHUD.SuspendHUD();
}

simulated function RestoreWeaponRendering()
{
    if (bSentinelControllerHidden && ActiveWeapon != None)
        class'VRBoneVisibility'.static.SetVisible(ActiveWeapon.MySkelMesh, 'LW_Weapon', true);
    bSentinelControllerHidden = false;
    if (PhysicalMelee != None) { PhysicalMelee.Release(); PhysicalMelee = None; }
    if (PhysicalBash != None) { PhysicalBash.Release(); PhysicalBash = None; }
    if (AF2011Barrels != None) { AF2011Barrels.Release(false); AF2011Barrels = None; }
    if (RiotShield != None) { RiotShield.Release(); RiotShield = None; }
    if (M14Scope != None) { M14Scope.Release(false); M14Scope = None; }
    if (Deadbolt != None) { Deadbolt.Release(); Deadbolt = None; }
    if (Ripcord != None) { Ripcord.Release(); Ripcord = None; }
    if (ActiveWeapon != None && ActiveWeapon.MySkelMesh != None && OriginalWeaponMaterials.Length > 0)
    {
        if (ActiveWeapon.MySkelMesh.bUseAsOccluder != bOriginalWeaponOccluder)
        {
            ActiveWeapon.MySkelMesh.bUseAsOccluder = bOriginalWeaponOccluder;
            ActiveWeapon.MySkelMesh.ForceUpdate(false);
        }
        ActiveWeapon.MySkelMesh.SetDepthPriorityGroup(OriginalWeaponDepthGroup);
        ActiveWeapon.MySkelMesh.SetViewOwnerDepthPriorityGroup(bOriginalWeaponOwnerDepth, OriginalWeaponOwnerDepthGroup);
        // Stock overrides also restore attached cartridge meshes (SW500).
        ActiveWeapon.SetFOV(OriginalWeaponFOV);
    }
    if (CartridgeRendering != None) CartridgeRendering.Restore();
    if (ReloadMeshPresentation != None) { ReloadMeshPresentation.Suspend(); ReloadMeshPresentation = None; }
    NativeReloadMagScale = 0;
    NativeReloadMagBoneCount = 0;
    // The stock flame SetFOV override updates pool zero twice. Restore both
    // pools and each pilot/spine particle from this presenter's own snapshot.
    if (FlameRendering != None) FlameRendering.Restore();
    if (M14Laser != None) { M14Laser.Release(false); M14Laser = None; }
    OriginalWeaponMaterials.Length = 0;
    NativeKeepWorldDepth = 0;
}

simulated function ConfigureWeaponRendering(KFWeapon W)
{
    local int I;
    if (W.IsA('KFWeap_Pistol_AF2011'))
    {
        AF2011Barrels = new(self) class'VRAF2011Barrels';
        AF2011Barrels.Capture(W);
    }
    // Binds lazily in PlaceWeapon: the live tree is not initialised on equip.
    // The same off-hand control carries the Bone Crusher's shield and the left
    // gauntlet of the Static Strikers and HRG Blast Brawlers, all on LW_Weapon.
    if (KFWeap_SMG_G18(W) != None || KFWeap_Blunt_MaceAndShield(W) != None
        || KFWeap_Blunt_PowerGloves(W) != None || KFWeap_HRG_BlastBrawlers(W) != None)
        RiotShield = new(self) class'VRRiotShield';
    if (W.IsA('KFWeap_Revolver_SW500') || W.IsA('KFWeap_Revolver_Rem1858'))
    {
        if (CartridgeRendering == None) CartridgeRendering = new(self) class'VRCartridgeRendering';
        CartridgeRendering.Capture(W);
    }
    if (ReloadMeshPresentation == None) ReloadMeshPresentation = new(self) class'VRReloadMeshPresentation';
    // Arm only. The weapon mesh is not tick-initialised on the equip frame and
    // hiding a bone on it there crashed the player spawn; PlaceWeapon captures
    // on the next frame instead.
    ReloadMeshPresentation.Arm(W);
    OriginalWeaponDepthGroup = W.MySkelMesh.DepthPriorityGroup;
    OriginalWeaponOwnerDepthGroup = W.MySkelMesh.ViewOwnerDepthPriorityGroup;
    bOriginalWeaponOwnerDepth = W.MySkelMesh.bUseViewOwnerDepthPriorityGroup;
    bOriginalWeaponOccluder = W.MySkelMesh.bUseAsOccluder;
    OriginalWeaponFOV = W.MySkelMesh.FOV;
    if (W.IsA('KFWeap_FlameBase'))
    {
        if (FlameRendering == None) FlameRendering = new(self) class'VRFlamePresentation';
        FlameRendering.StockFOV = OriginalWeaponFOV;
        FlameRendering.Capture(W);
    }
    OriginalWeaponMaterials.Length = W.MySkelMesh.GetNumElements();
    for (I = 0; I < OriginalWeaponMaterials.Length; ++I)
        OriginalWeaponMaterials[I] = W.MySkelMesh.GetMaterial(I);
    if (W.bHasLaserSight)
    {
        M14Laser = new(self) class'VRM14Laser';
        M14Laser.StockFOV = OriginalWeaponFOV;
        M14Laser.Capture(W);
    }
    if (W.Class.Name == 'KFWeap_Rifle_M14EBR')
    {
        M14Scope = new(self) class'VRM14Scope';
        if (!M14Scope.Initialize(self, W)) { M14Scope = None; `log("KF2VR_M14 scope-unavailable"); }
    }
    else if (W.Class.Name == 'KFWeap_AssaultRifle_FNFal')
    {
        M14Scope = new(self) class'VRM14Scope';
        if (!M14Scope.Initialize(self, W)) { M14Scope = None; `log("KF2VR_FNFAL scope-unavailable"); }
    }
    else if (W.Class.Name == 'KFWeap_Rifle_M99' || W.Class.Name == 'KFWeap_Rifle_RailGun'
        || W.Class.Name == 'KFWeap_Rifle_HRGIncision' || W.Class.Name == 'KFWeap_HVStormCannon'
        || W.Class.Name == 'KFWeap_HRG_CranialPopper'
        || W.Class.Name == 'KFWeap_Bow_Crossbow' || W.Class.Name == 'KFWeap_Rifle_ParasiteImplanter'
        || W.Class.Name == 'KFWeap_AssaultRifle_FAMAS' || W.Class.Name == 'KFWeap_HRG_Crossboom')
    {
        M14Scope = new(self) class'VRM14Scope';
        if (!M14Scope.Initialize(self, W)) { M14Scope = None; `log("KF2VR_SCOPE scope-unavailable" @ W.Class.Name); }
    }
    // KF2Breacher compiles separately, so match its class by name.
    if (W.IsA('BreacherDeadbolt'))
    {
        Deadbolt = new(self) class'VRDeadboltPresentation';
        if (!Deadbolt.Initialize(self, W)) { Deadbolt = None; `log("KF2VR_DEADBOLT presentation-unavailable"); }
    }
    if (W.IsA('BreacherRipcord'))
    {
        Ripcord = new(self) class'VRRipcordPresentation';
        if (!Ripcord.Initialize(self, W)) { Ripcord = None; `log("KF2VR_RIPCORD presentation-unavailable"); }
    }
    // Keep the complete stock 1P material instances, including their blood,
    // skin, reflection and custom lighting parameters. Native preserves world
    // depth through this mesh's original forward lighting pass.
    `log("KF2VR_HANDS weapon-rendering weapon=" $ W.Class @ "materials=" $ OriginalWeaponMaterials.Length
        @ "shader=stock-first-person");
}

simulated function bool HasOriginalWeaponMaterials(KFWeapon W)
{
    local int I;
    if (OriginalWeaponMaterials.Length == 0 || OriginalWeaponMaterials.Length != W.MySkelMesh.GetNumElements()) return false;
    for (I = 0; I < OriginalWeaponMaterials.Length; ++I)
    {
        // The optic uses a private child of its stock material so capture
        // parameters never mutate a shared or original lens instance.
        if (M14Scope != None && I == M14Scope.Weapon.ScopeMICIndex
            && W.MySkelMesh.GetMaterial(I) == M14Scope.Lens
            && M14Scope.Lens.Parent == M14Scope.OriginalLens) continue;
        if (W.MySkelMesh.GetMaterial(I) != OriginalWeaponMaterials[I]) return false;
    }
    return true;
}

// Called after the local camera finishes its stock update, including native
// camera animations/modifiers that bypass scripted shake entry points. Keep
// the living first-person view on the controller and the pawn's smoothed eye
// position; stereo applies the tracked HMD pose on top. Menus, death and other
// view targets retain their separate camera lifecycle.
simulated function EnforceCameraComfort()
{
    if (!IsLocalVRContext() || !bNativeEnabled
        || PC == None || !PC.IsLocalController() || Human == None || Human.Health <= 0 || PC.Pawn != Human
        || PC.PlayerCamera == None || PC.PlayerCamera.ViewTarget.Target != Human
        || !PC.UsingFirstPersonCamera()) return;
    if (Normalize(PC.PlayerCamera.CameraCache.POV.Rotation - PC.Rotation) != rot(0,0,0)
        || VSize(PC.PlayerCamera.CameraCache.POV.Location - VREyeLocation()) > 0.0001)
        ++CameraComfortCorrections;
    PC.PlayerCamera.CameraCache.POV.Rotation = PC.Rotation;
    PC.PlayerCamera.CameraCache.POV.Location = VREyeLocation();
    // VRComfortEffects captures cosmetic lens lifetimes before removal at the
    // viewport boundary. Removing them here would lose lens-only blood cues.
}

// Sample the authored grip on an independent, non-playing Idle skeleton.
// Sampling the live mesh during Equip captures an animated/tweened hand pose;
// waiting for its Idle leaves the entire first equip outside tracked control.
// This component never renders, emits notifies, or modifies the stock tree.
simulated function int AuthoredPrimaryIndex()
{
    return (WeaponProfiles[ActiveProfile].bPhysicalLowerHandlePrimary
        || WeaponProfiles[ActiveProfile].bLeftHandPrimary) ? 0 : 1;
}

simulated function CalibrateGripPose(KFWeapon W)
{
    local AnimTree Template;
    local AnimNodeSequence Seq;
    local vector RootPos, HandPos, SupportPos;
    local quat RootQ, HandQ, SupportQ;
    local int I;
    local name RootBone, SupportBone;
    bMeasuredSightLine = class'VRWeaponSightProfiles'.static.Find(
        WeaponProfiles[ActiveProfile].WeaponClassName, MeasuredSightOrigin, MeasuredSightDirection,
        SightLinePolicy, MeasuredSightBone);
    if (MeasuredSightBone == '') MeasuredSightBone = WeaponProfiles[ActiveProfile].RootBone;
    SupportPoseAnimSets.Length = 0;
    Template = new(self) class'AnimTree';
    Seq = new(Template) class'AnimNodeSequence';
    Seq.NodeName = 'VRGripReference';
    Seq.bNoNotifies = true;
    Template.Children[0].Anim = Seq;
    Template.Children[0].Weight = 1;
    GripPoseMesh = new(self) class'KFSkeletalMeshComponent';
    GripPoseMesh.SetSkeletalMesh(W.MySkelMesh.SkeletalMesh);
    GripPoseMesh.AnimSets = W.MySkelMesh.AnimSets;
    GripPoseMesh.bUpdateSkelWhenNotRendered = true;
    GripPoseMesh.bTickAnimNodesWhenNotRendered = true;
    GripPoseMesh.SetHidden(true);
    GripPoseMesh.SetAnimTreeTemplate(Template);
    Seq = AnimNodeSequence(GripPoseMesh.FindAnimNode('VRGripReference'));
    if (Seq == None) return;
    Seq.SetAnim(WeaponProfiles[ActiveProfile].IdleAnimation);
    if (Seq.AnimSeq == None) return;
    Seq.SetPosition(0, false);
    Seq.bPlaying = false;
    AttachComponent(GripPoseMesh);
    // A full attachment initializes this fresh skeleton; subsequent live
    // placement only needs transform updates and leaves animation evaluation.
    GripPoseMesh.ForceUpdate(false);
    RootBone = WeaponProfiles[ActiveProfile].RootBone;
    SupportBone = WeaponProfiles[ActiveProfile].SupportBone;
    RootPos = GripPoseMesh.GetBoneLocation(RootBone);
    RootQ = GripPoseMesh.GetBoneQuaternion(RootBone);
    IdleRootPosition = GripPoseMesh.GetBoneLocation(RootBone, 1);
    IdleRootRotation = GripPoseMesh.GetBoneQuaternion(RootBone, 1);
    for (I = 0; I < 2; ++I)
    {
        HandPos = GripPoseMesh.GetBoneLocation(HandBone(I));
        HandQ = GripPoseMesh.GetBoneQuaternion(HandBone(I));
        GripInWeapon[I] = QuatRotateVector(QuatInvert(RootQ), HandPos - RootPos);
        GripRotationInWeapon[I] = QuatProduct(QuatInvert(RootQ), HandQ);
    }
    SupportGripOffset = vect(0,0,0);
    SupportGripRotation = QuatFromRotator(rot(0,0,0));
    for (I = 0; I < 2; ++I)
    {
        SupportGripOffsetInWeapon[I] = vect(0,0,0);
        SupportGripRotationInWeapon[I] = QuatFromRotator(rot(0,0,0));
    }
    if (SupportBone != '')
    {
        SupportPos = GripPoseMesh.GetBoneLocation(SupportBone);
        SupportQ = GripPoseMesh.GetBoneQuaternion(SupportBone);
        for (I = 0; I < 2; ++I)
        {
            SupportGripOffsetInWeapon[I] = QuatRotateVector(QuatInvert(SupportQ),
                GripPoseMesh.GetBoneLocation(HandBone(I)) - SupportPos);
            SupportGripRotationInWeapon[I] = QuatProduct(QuatInvert(SupportQ),
                GripPoseMesh.GetBoneQuaternion(HandBone(I)));
        }
    }
    // Fan-hammer pistols have no authored wrap grip. Borrow only the stock
    // 9mm's support pose, fitted to this gun's unchanged primary wrist.
    if (WeaponProfiles[ActiveProfile].bUseSharedPistolBrace)
    {
        if (!class'VRPistolBracePose'.static.Calibrate(self)) return;
        // The donor pose replaces the fan-hammer support, including the
        // role-indexed snapshot used on future equips and left-hand binding.
        SupportGripOffsetInWeapon[0] = SupportGripOffset;
        SupportGripRotationInWeapon[0] = SupportGripRotation;
    }
    // Fire Axe and Abomination Axe author the left wrist at the lower butt
    // grip and the right at the upper shaft. Use the lower hand as primary so
    // tracked placement seats the axe by the handle rather than under its head.
    if (AuthoredPrimaryIndex() == 0)
    {
        PrimaryGrip = GripInWeapon[0];
        SupportGrip = GripInWeapon[1];
        SupportGripOffset = SupportGripOffsetInWeapon[1];
        SupportGripRotation = SupportGripRotationInWeapon[1];
    }
    else
    {
        PrimaryGrip = GripInWeapon[1];
        SupportGrip = GripInWeapon[0];
        SupportGripOffset = SupportGripOffsetInWeapon[0];
        SupportGripRotation = SupportGripRotationInWeapon[0];
    }
    SlideBasePrimaryGrip = PrimaryGrip; PrimarySlideWritten = PrimaryGrip; PrimarySlide = 0; bPrimarySlideSeeded = false;
    bCalibrated = true;
    NativeWeaponReady = 1;
    `log("KF2VR_HANDS grip-calibrated weapon=" $ W.Class @ "right=" $ GripInWeapon[1]
        @ "left=" $ GripInWeapon[0] @ "supportBone=" $ SupportBone @ "supportOffset=" $ SupportGripOffset
        @ "pose=" $ Seq.AnimSeqName @ "source=independent-idle state=" $ W.GetStateName());
}

simulated function bool IsWeaponReadying(KFWeapon W)
{
    return W != None && (W.IsInState('WeaponEquipping') || W.IsInState('WeaponPuttingDown')
        || W.IsInState('WeaponAbortEquip'));
}

// A tracked gun does not run with the desktop arms. Stock sprint clips also
// move the gun's own parts (the Tommy Gun's Sprint_Loop slides its seated drum
// 2.6 UU forward for the left hand), so a held gun keeps its Idle instead.
// Sprint timing is stock's timers, never these clips' ends.
simulated function HoldIdleThroughSprint(KFWeapon W)
{
    local name Sequence;
    if (W == None || W.WeaponAnimSeqNode == None || W.WeaponAnimSeqNode.AnimSeq == None
        || HasStaleWeaponAnimNode(W) || ActiveProfile < 0 || ActiveProfile >= WeaponProfiles.Length
        || WeaponProfiles[ActiveProfile].IdleAnimation == '') return;
    Sequence = W.WeaponAnimSeqNode.AnimSeqName;
    if (Sequence == W.GetSprintStartAnimName() || Sequence == W.GetSprintLoopAnimName()
        || Sequence == W.GetSprintEndAnimName())
        W.PlayAnimation(WeaponProfiles[ActiveProfile].IdleAnimation, 0.0, true, 0.2);
}

simulated function bool IsIdleWeaponAnimation(KFWeapon W)
{
    local name Sequence;
    if (W == None || W.WeaponAnimSeqNode == None || ActiveProfile < 0) return false;
    Sequence = W.WeaponAnimSeqNode.AnimSeqName;
    return Sequence == WeaponProfiles[ActiveProfile].IdleAnimation
        || W.IdleAnims.Find(Sequence) != INDEX_NONE || W.IdleSightedAnims.Find(Sequence) != INDEX_NONE;
}

// Reproduce stock's own resolution order for the node its live mesh evaluates:
// KFWeapon.PostInitAnimTree takes 'WeaponSeq', and Weapon.GetWeaponAnimNodeSeq
// falls back to the tree's first child, or to a legacy treeless sequence.
// Returning None means the live node could not be identified, never that the
// cached one is wrong.
simulated function AnimNodeSequence ResolveLiveWeaponAnimNode(KFWeapon W)
{
    local AnimNodeSequence Live;
    local AnimTree Tree;
    if (W == None || W.MySkelMesh == None) return None;
    Live = AnimNodeSequence(W.MySkelMesh.FindAnimNode('WeaponSeq'));
    if (Live != None) return Live;
    Tree = AnimTree(W.MySkelMesh.Animations);
    if (Tree != None)
    {
        if (Tree.Children.Length > 0) return AnimNodeSequence(Tree.Children[0].Anim);
        return None;
    }
    return AnimNodeSequence(W.MySkelMesh.Animations);
}

// KFWeapon caches WeaponAnimSeqNode once and only re-resolves it in Activate
// when the cache is None, so a stow's DetachComponent and the redraw's
// AttachComponent can leave that pointer on an orphaned node still reporting
// the sequence the gun was put away on, while the live skeleton evaluates a
// freshly initialised tree. Claim staleness only when a different live node is
// positively identified: an unresolvable one keeps the stock cache and its
// behaviour rather than silently disabling action motion for that weapon.
simulated function bool HasStaleWeaponAnimNode(KFWeapon W)
{
    local AnimNodeSequence Cached, Live;
    if (W == None || W.WeaponAnimSeqNode == None) return false;
    Cached = W.WeaponAnimSeqNode;
    Live = ResolveLiveWeaponAnimNode(W);
    return Live != None && Live != Cached;
}

// A physical reload (VRInteractiveReload) leaves the gun where the player holds
// it: they turn it over and work it themselves. Parts still animate.
simulated function bool InteractiveReloadHolds(KFWeapon W)
{
    local VRHandsBridge Root;
    Root = RootBridge != None ? RootBridge : self;
    return Root.HandInventory != None && Root.HandInventory.Input != None
        && ((Root.HandInventory.Input.Reloads != None && Root.HandInventory.Input.Reloads.HoldsPose(W))
            || (Root.HandInventory.Input.Bow != None && Root.HandInventory.Input.Bow.HoldsPose(W)));
}

// A healer's team clips reach the syringe out toward the patient, which reads
// correctly on a tracked hand and stays. The self-heal clips instead swing the
// whole weapon root back toward the desktop chest pose, so on a tracked hand
// the wrist appears to rotate backwards into the player. Drop the root rotation
// for those alone; the plunger and needle still animate, and healing a teammate
// keeps its authored swing.
simulated function bool IsSelfHealAnimation(KFWeapon W)
{
    local name Sequence;
    if (KFWeap_HealerBase(W) == None || W.WeaponAnimSeqNode == None
        || W.WeaponAnimSeqNode.AnimSeq == None || HasStaleWeaponAnimNode(W)) return false;
    Sequence = W.WeaponAnimSeqNode.AnimSeqName;
    return Sequence == class'KFWeap_HealerBase'.const.HealSelfAnim
        || Sequence == class'KFWeap_HealerBase'.const.HealSelfReloadAnim
        || Sequence == class'KFWeap_HealerBase'.const.QuickHealAnim;
}

// Charging keeps the Husk's articulated parts moving without allowing its
// desktop arm choreography to steer the tracked bore. Release clips retain
// their authored firing motion.
simulated function bool IsHuskChargeAnimation(KFWeapon W)
{
    local name Sequence;
    if (W == None || W.Class != class'KFWeap_HuskCannon' || W.WeaponAnimSeqNode == None
        || W.WeaponAnimSeqNode.AnimSeq == None || HasStaleWeaponAnimNode(W)) return false;
    Sequence = W.WeaponAnimSeqNode.AnimSeqName;
    return Sequence == W.FireLoopStartAnim || Sequence == W.FireLoopStartSightedAnim
        || Sequence == W.FireLoopAnim || Sequence == W.FireLoopSightedAnim;
}

simulated function bool IsPassiveWeaponAnimation(KFWeapon W)
{
    local name Sequence;
    if (W == None || (!UsesFirearmProfile(W) && !W.IsA('KFWeap_MeleeBase')
        && W.Class != class'KFWeap_Healer_Syringe')) return false;
    if (IsIdleWeaponAnimation(W) || W.IsInState('WeaponSprinting')) return true;
    if (W.WeaponAnimSeqNode == None) return true;
    // An orphaned cache names an action the live skeleton is not playing. Its
    // sequence is not evidence of one, so it cannot authorise the action delta.
    if (HasStaleWeaponAnimNode(W)) return true;
    // A just-attached mesh, and one stowed and redrawn, carries a sequence node
    // holding no animation. Its evaluated pose is the skeleton's reference pose,
    // not the authored idle CalibrateGripPose sampled for IdleRootRotation, so
    // composing an action delta against it rotates the gun and the hands
    // attached to it by the difference between the two and holds that error
    // until the next ConfigureWeapon. An empty node is not a deliberate action.
    if (W.WeaponAnimSeqNode.AnimSeq == None) return true;
    Sequence = W.WeaponAnimSeqNode.AnimSeqName;
    // Stock put-down and aborted equips leave their last frame on the node:
    // PutAway holds the gun lowered and turned ~90 degrees. When a trader sale
    // hands the 9mm back without a fresh equip, that frame would be composed
    // as an action and turn the gun and its hand until the next weapon swap.
    // The readying states are handled above; outside them these are leftovers.
    if (Sequence == W.GetWeaponPutDownAnimName() || Sequence == W.GetEquipAnimName()) return true;
    // The sprint outro can continue in Active. Inspect also runs in Active,
    // so the state alone cannot distinguish deliberate actions from sway.
    return Sequence == W.GetSprintStartAnimName() || Sequence == W.GetSprintLoopAnimName()
        || Sequence == W.GetSprintEndAnimName();
}

simulated function EnforceWeaponMotion(KFWeapon W)
{
    local bool bPoseChanged;
    if (!bWeaponMotionConfigured || W != ActiveWeapon) return;
    // Stock Active.BeginState and animation notifies can restore these layers.
    // Keep the movement-only additive off during actions as well as idle.
    bPoseChanged = W.bEnableTiltSkelControl;
    W.bEnableTiltSkelControl = false;
    W.bUseAdditiveMoveAnim = false;
    if (W.IdleBobBlendNode != None)
    {
        bPoseChanged = bPoseChanged || W.IdleBobBlendNode.Child2Weight != 0;
        W.ToggleAdditiveBobAnim(false, 0);
    }
    // Automatic fidgets and reload-button inspections share the same clips.
    // Remove only the automatic timer; preserve CanReload's explicit request.
    W.ClearTimer('IdleFidgetTimer');
    if (IsIdleWeaponAnimation(W))
    {
        // An action can return to Idle at time zero before its cached bones
        // have changed. Refresh that first idle pose as well as later time edits.
        bPoseChanged = bPoseChanged || !bIdlePoseFrozen || W.WeaponAnimSeqNode.CurrentTime != 0;
        W.WeaponAnimSeqNode.SetPosition(0, false);
        W.WeaponAnimSeqNode.bPlaying = false;
        bIdlePoseFrozen = true;
    }
    else bIdlePoseFrozen = false;
    // A transform-only update can retain the previous idle pose for the pump
    // or barrel attachment. Refresh the skeleton when a passive layer changes.
    // Action sequences, tween timing, empty-mag locks and notifies stay stock.
    if (bPoseChanged && W.MySkelMesh != None) W.MySkelMesh.ForceSkelUpdate();
}

simulated function RestoreWeaponMotion()
{
    if (!bWeaponMotionConfigured || ActiveWeapon == None) return;
    ActiveWeapon.bUseAdditiveMoveAnim = bOriginalAdditiveMoveAnim;
    ActiveWeapon.bEnableTiltSkelControl = bOriginalWeaponTilt;
    if (bIdlePoseFrozen && IsIdleWeaponAnimation(ActiveWeapon)) ActiveWeapon.WeaponAnimSeqNode.bPlaying = true;
    if (ActiveWeapon.IsInState('Active'))
    {
        ActiveWeapon.StartIdleFidgetTimer();
        ActiveWeapon.ToggleAdditiveBobAnim(!ActiveWeapon.bUsingSights);
    }
    bWeaponMotionConfigured = false;
    bIdlePoseFrozen = false;
}

simulated function ClearHandAttachments()
{
    local int I;
    // The ghost is independently attached to this presenter, so releasing
    // its posed hand does not remove it. A suspended presenter will not get
    // another placement tick to fade that old world-space copy away.
    GhostAlpha = 0;
    if (GhostHand != None)
    {
        if (!GhostHand.HiddenGame) GhostHand.SetHidden(true);
        if (GhostHand.ParentAnimComponent != None) GhostHand.SetParentAnimComponent(None);
    }
    for (I = 0; I < 2; ++I)
    {
        if (AttachedHands[I] != None)
        {
            AttachedHands[I].DetachFromAny();
            AttachedHands[I] = None;
        }
        if (Arms != None && AttachedHandBones[I] != '') class'VRBoneVisibility'.static.SetVisible(Arms, HandBone(I), true);
        AttachedHandBones[I] = '';
    }
}

// A physical reload hides the free hand and draws its own on the slide or
// ammunition, away from the tracked wrist the hidden Arms bone still follows.
simulated function VRReloadHandPose ReloadDrawnHand(int I)
{
    local VRInteractiveReload Reloads;
    if (RootBridge != None || HandInventory == None || HandInventory.Input == None) return None;
    if (HandInventory.Input.Bow != None && HandInventory.Input.Bow.CoversHand(I)
        && HandInventory.Input.Bow.DrawHand.bVisible) return HandInventory.Input.Bow.DrawHand;
    Reloads = HandInventory.Input.Reloads;
    if (Reloads != None && Reloads.LeverHand != None && Reloads.LeverHand.CoversHand(I))
        return Reloads.LeverHand.Pose;
    if (Reloads != None && Reloads.ManualAction != None && Reloads.ManualAction.LeverHand != None
        && Reloads.ManualAction.LeverHand.CoversHand(I)) return Reloads.ManualAction.LeverHand.Pose;
    if (Reloads == None) return DrawnHandPose(I);
    if (Reloads.ReloadHand != None && Reloads.ReloadHand.bVisible
        && Reloads.ReloadHand.Hand == I && Reloads.CoversHand(I)) return Reloads.ReloadHand;
    // Secondary ammunition draws its own hand. Wrist equipment must follow
    // that visible pose while the tracked free-hand rig is hidden.
    if (Reloads.Secondary != None && Reloads.Secondary.CoversHand(I)
        && Reloads.Secondary.ActionPose.Hand == I) return Reloads.Secondary.ActionPose;
    return DrawnHandPose(I);
}

// Every owner of a posed hand (magazine recovery, Brawlers, crossbow cocking,
// mechanism and break-action hands, and the ones listed above) draws through
// VRReloadHandPose.ApplyTransform, which records itself here. Wrist equipment
// then follows whichever posed hand is actually visible, without each new
// owner having to be added to the list above.
simulated function NoteDrawnHand(VRReloadHandPose P)
{
    if (RootBridge != None) { RootBridge.NoteDrawnHand(P); return; }
    if (P != None && P.Hand >= 0 && P.Hand <= 1) DrawnHandPoses[P.Hand] = P;
}

simulated function VRReloadHandPose DrawnHandPose(int I)
{
    local VRReloadHandPose P;
    if (I < 0 || I > 1) return None;
    P = DrawnHandPoses[I];
    if (P == None || !P.bVisible || P.Hand != I || P.Mesh == None || P.Mesh.HiddenGame) return None;
    return P;
}

simulated function vector RenderedHandPosition(int I)
{
    local VRWeaponRuntime R;
    local VRReloadHandPose Drawn;
    Drawn = ReloadDrawnHand(I);
    if (Drawn != None) return Drawn.LastWrist;
    if (RootBridge == None && HandInventory != None && HandInventory.WorldCatchHands != None
        && HandInventory.WorldCatchHands.CoversHand(I)) return Arms.GetBoneLocation(HandBone(I));
    // Independent held hands belong to the exact item's presenter. The root
    // Arms bones are hidden while occupied and can retain an old neutral pose.
    // Wrist equipment and the watch must follow the visible hand, not that rig.
    if (RootBridge == None && HandInventory != None && HandInventory.Registry != None)
    {
        R = HandInventory.Registry.GetPrimary(I);
        if (R == None) R = HandInventory.Registry.GetSupport(I);
        if (R != None && R.Presenter != None && R.Presenter != self)
            return R.Presenter.RenderedHandPosition(I);
        // PlaceAll owns the free wrist. A previous weapon attachment may
        // still be cached here, but cannot own the watch or a held grenade.
        return Arms.GetBoneLocation(HandBone(I));
    }
    if (AttachedHandBones[I] != '' && AttachedHands[I] != None)
        return AttachedHands[I].GetBoneLocation(HandBone(I));
    return Arms.GetBoneLocation(HandBone(I));
}

simulated function quat RenderedHandRotation(int I)
{
    local VRWeaponRuntime R;
    local VRReloadHandPose Drawn;
    Drawn = ReloadDrawnHand(I);
    if (Drawn != None) return Drawn.LastWristQ;
    if (RootBridge == None && HandInventory != None && HandInventory.WorldCatchHands != None
        && HandInventory.WorldCatchHands.CoversHand(I)) return Arms.GetBoneQuaternion(HandBone(I));
    if (RootBridge == None && HandInventory != None && HandInventory.Registry != None)
    {
        R = HandInventory.Registry.GetPrimary(I);
        if (R == None) R = HandInventory.Registry.GetSupport(I);
        if (R != None && R.Presenter != None && R.Presenter != self)
            return R.Presenter.RenderedHandRotation(I);
        return Arms.GetBoneQuaternion(HandBone(I));
    }
    if (AttachedHandBones[I] != '' && AttachedHands[I] != None)
        return AttachedHands[I].GetBoneQuaternion(HandBone(I));
    return Arms.GetBoneQuaternion(HandBone(I));
}

// Freeze the authored fingers once, then compose anchor -> component -> wrist.
// No world-space wrist target or per-frame skeletal solve participates in a
// grip. UE3 updates the child transform with the very same animated gun bone.
simulated function UpdateHandAttachment(KFWeapon W, int I, name BoneName, vector GripPosition, quat GripRotation,
    optional bool bRetargetedContact, optional name PoseClip, optional float PoseTime, optional int SourceOverride = -1)
{
    local KFSkeletalMeshComponent HandMesh;
    local AnimTree Template;
    local AnimNodeSequence Seq;
    local vector LocalWrist, RelativePosition;
    local quat LocalWristQ, RelativeQ;
    local int SourceHand;
    if (BoneName == '')
    {
        if (AttachedHandBones[I] != '')
        {
            AttachedHands[I].DetachFromAny();
            AttachedHands[I] = None;
            AttachedHandBones[I] = '';
            class'VRBoneVisibility'.static.SetVisible(Arms, HandBone(I), true);
            bFreeHandPoseNeedsUpdate = true;
        }
        return;
    }
    if (AttachedHandBones[I] == BoneName && AttachedHands[I] != None
        && W.MySkelMesh.IsComponentAttached(AttachedHands[I], BoneName)) return;
    if (AttachedHands[I] != None) AttachedHands[I].DetachFromAny();
    HandMesh = new(self) class'KFSkeletalMeshComponent';
    HandMesh.bUseAsOccluder = false;
    // Its fingers move by bones too: report them to the velocity pass.
    HandMesh.bPerBoneMotionBlur = true;
    HandMesh.SetSkeletalMesh(FloatingHandsMesh);
    class'VRHandBounds'.static.Apply(HandMesh);
    HandMesh.SetMaterial(0, GetFloatingHandsMaterial());
    HandMesh.SetFOV(0);
    SourceHand = I == WeaponHand ? AuthoredPrimaryIndex() : 1 - AuthoredPrimaryIndex();
    if (PresentedItem != None && PresentedItem.PrimaryHand >= 0)
        SourceHand = I == PresentedItem.PrimaryHand
            ? AuthoredPrimaryIndex() : 1 - AuthoredPrimaryIndex();
    else if (PresentedItem != None)
        SourceHand = 1 - AuthoredPrimaryIndex();
    if (SourceOverride == 0 || SourceOverride == 1) SourceHand = SourceOverride;
    if (SourceHand == 0 && SupportPoseAnimSets.Length > 0)
        HandMesh.AnimSets = SupportPoseAnimSets;
    else HandMesh.AnimSets = W.MySkelMesh.AnimSets;
    HandMesh.bUpdateSkelWhenNotRendered = true;
    HandMesh.bTickAnimNodesWhenNotRendered = true;
    HandMesh.CastShadow = false;
    HandMesh.bCastDynamicShadow = false;
    HandMesh.SetLightingChannels(Arms.LightingChannels);
    UseWorldRendering(HandMesh);
    Template = new(self) class'AnimTree';
    Seq = new(Template) class'AnimNodeSequence';
    Seq.NodeName = 'VRBoundGrip';
    Seq.bNoNotifies = true;
    Template.Children[0].Anim = Seq;
    Template.Children[0].Weight = 1;
    HandMesh.SetAnimTreeTemplate(Template);
    Seq = AnimNodeSequence(HandMesh.FindAnimNode('VRBoundGrip'));
    // A sampled contact freezes its own stock fingers; otherwise the idle grip.
    if (PoseClip != '') Seq.SetAnim(PoseClip);
    if (PoseClip == '' || Seq.AnimSeq == None)
    {
        Seq.SetAnim(WeaponProfiles[ActiveProfile].IdleAnimation);
        PoseTime = 0;
    }
    Seq.SetPosition(PoseTime, false);
    Seq.bPlaying = false;
    AttachComponent(HandMesh);
    HandMesh.ForceUpdate(false);
    if (PresentedItem != None)
    {
        if (!class'VRHandRolePose'.static.Apply(self, HandMesh, SourceHand, I))
        {
            HandMesh.DetachFromAny();
            AttachedHands[I] = None;
            AttachedHandBones[I] = '';
            class'VRBoneVisibility'.static.SetVisible(Arms, HandBone(I), true);
            return;
        }
        if (!bRetargetedContact)
            GripRotation = class'VRHandRolePose'.static.RetargetWrist(self, SourceHand, I, GripRotation);
    }
    // HideBone indexes the evaluated SpaceBases array. A newly created mesh
    // has a valid skeleton but no pose array until attachment/update, so hiding
    // the unused hand before this point asserts in the native engine.
    class'VRBoneVisibility'.static.SetVisible(HandMesh, HandBone(1 - I), false);
    HandMesh.ForceUpdate(false);
    // Space=1 excludes the mesh asset's Origin/RotOrigin, although rendering
    // includes them. Sample against this actor's attachment frame instead so
    // the fixed grip also cancels the imported hand mesh's 90-degree basis.
    LocalWrist = QuatRotateVector(QuatInvert(QuatFromRotator(Rotation)),
        HandMesh.GetBoneLocation(HandBone(I)) - Location);
    LocalWristQ = QuatProduct(QuatInvert(QuatFromRotator(Rotation)), HandMesh.GetBoneQuaternion(HandBone(I)));
    RelativeQ = QuatProduct(GripRotation, QuatInvert(LocalWristQ));
    RelativePosition = GripPosition - QuatRotateVector(RelativeQ, LocalWrist);
    FitSupportWrist(W, HandMesh, I, LocalWrist, RelativePosition, RelativeQ);
    CaptureBraceFrame(HandMesh, I, LocalWrist, RelativePosition, RelativeQ);
    HandMesh.DetachFromAny();
    W.MySkelMesh.AttachComponent(HandMesh, BoneName, RelativePosition, QuatToRotator(RelativeQ));
    AttachedRelative[I] = RelativePosition;
    AttachedRotation[I] = QuatToRotator(RelativeQ);
    AttachedSlide[I] = 0;
    bReverseAttached[I] = 0;
    AttachedFingerFrame[I] = (PoseClip == KnifeTwirlClip && PoseClip != '') ? int(PoseTime / FMax(ReverseFrameTime, 0.001) + 0.5) : -1;
    AttachedHands[I] = HandMesh;
    AttachedHandBones[I] = BoneName;
    OtherHandRevealLogged[I] = 0;
    class'VRBoneVisibility'.static.SetVisible(Arms, HandBone(I), false);
    `log("KF2VR_HANDS bone-attached weapon=" $ W.Class @ "hand=" $ I @ "bone=" $ BoneName);
}

// The custom glove extends farther behind the wrist than the stock hand.
// Swing the complete frozen hand around its middle knuckle, preserving its
// finger curl, geometry and contact pivot. This changes presentation only;
// acquisition, two-hand aim and the weapon's support anchor stay authored.
simulated function FitSupportWrist(KFWeapon W, KFSkeletalMeshComponent HandMesh, int I,
    vector LocalWrist, out vector RelativePosition, out quat RelativeQ)
{
    local float Degrees, AxisDegrees;
    local vector Pivot, Thumb, Palm, Forward, Axis, FixedContact;
    local quat InvActor, Swing;
    local name Middle, Index, Pinky;
    // The current art has an extended left cuff for the watch; the right
    // glove ends at the wrist and already clears these authored contacts.
    if (I != 0) return;
    if (PresentedItem != None)
    {
        if (PresentedItem.SupportHand != I) return;
    }
    else if (I == WeaponHand) return;
    AxisDegrees = 180;
    if (W.Class == class'KFWeap_AssaultRifle_SCAR') Degrees = 14;
    // Kvasir94 (10-30, #134): the cuff still clipped the magazine at 12 degrees,
    // "try rotating the wrist out". The static sweep (stock idle, current glove)
    // clears at 12 with only 5 mm, which play showed is not enough; 18 at 180
    // leaves 2.2 cm for a 3.1 cm wrist shift, pivoting on the middle knuckle.
    else if (W.Class == class'KFWeap_AssaultRifle_AK12') Degrees = 18;
    else if (W.Class == class'KFWeap_AssaultRifle_MKB42') Degrees = 8;
    else if (W.Class == class'KFWeap_AssaultRifle_M16M203') Degrees = 10;
    else if (W.Class == class'KFWeap_Rifle_M14EBR') Degrees = 4;
    else if (W.Class == class'KFWeap_SMG_MP5RAS') Degrees = 2;
    else if (W.Class == class'KFWeap_SMG_MP7') Degrees = 6;
    else if (W.Class == class'KFWeap_SMG_Kriss') Degrees = 12;
    else if (W.Class == class'KFWeap_Shotgun_ElephantGun') Degrees = 8;
    else if (W.Class == class'KFWeap_Shotgun_DoubleBarrel') Degrees = 2;
    else if (W.Class == class'KFWeap_AssaultRifle_FAMAS') { Degrees = 4; AxisDegrees = 135; }
    else if (W.Class == class'KFWeap_AssaultRifle_AR15') { Degrees = 6; AxisDegrees = 225; }
    else if (W.Class == class'KFWeap_AssaultRifle_FNFal') { Degrees = 13; AxisDegrees = 195; }
    else if (W.Class == class'KFWeap_LMG_MG3') { Degrees = 8; AxisDegrees = 270; }
    // Hand art revision 88 (watch 2.5 cm up the forearm, longer bracer): at 6
    // the watch crossed the Stoner; tools/measure_support_cuff.py clears at 9.
    else if (W.Class == class'KFWeap_LMG_Stoner63A') { Degrees = 9; AxisDegrees = 225; }
    else if (W.Class == class'KFWeap_AssaultRifle_Medic') { Degrees = 12; AxisDegrees = 225; }
    // Kvasir94 (10-29, #16): the 13 degree turn still clipped, "turn out more".
    // 24 at 180 is the sweep's clearing candidate: cuff crossings 653 -> 0,
    // 1.7 mm clearance, 4.1 cm wrist shift (grip-fit-inspection/commando-axis).
    else if (W.Class == class'KFWeap_AssaultRifle_Thompson') { Degrees = 24; AxisDegrees = 180; }
    else return;
    Middle = class'VRHandRolePose'.static.FingerBone(I, 2, 1);
    Index = class'VRHandRolePose'.static.FingerBone(I, 1, 1);
    Pinky = class'VRHandRolePose'.static.FingerBone(I, 4, 1);
    if (HandMesh.MatchRefBone(Middle) < 0 || HandMesh.MatchRefBone(Index) < 0
        || HandMesh.MatchRefBone(Pinky) < 0) return;
    InvActor = QuatInvert(QuatFromRotator(Rotation));
    Pivot = QuatRotateVector(InvActor, HandMesh.GetBoneLocation(Middle) - Location);
    Forward = Normal(Pivot - LocalWrist);
    Thumb = QuatRotateVector(InvActor, HandMesh.GetBoneLocation(Index) - HandMesh.GetBoneLocation(Pinky));
    Thumb = Normal(Thumb - Forward * (Thumb dot Forward));
    if (VSizeSq(Forward) < 0.9 || VSizeSq(Thumb) < 0.9) return;
    Palm = Normal(Forward cross Thumb);
    // The measured exports reflect Y (ActorX -> native UE3). Rotation axes
    // are axial vectors: -S*axis, while the cross product already supplies
    // the sign for the palm term. See tools/re/actorx_coordinates.py.
    Axis = -Thumb * Cos(AxisDegrees * Pi / 180.0) + Palm * Sin(AxisDegrees * Pi / 180.0);
    Swing = QuatFromAxisAndAngle(QuatRotateVector(RelativeQ, Axis), Degrees * Pi / 180.0);
    FixedContact = RelativePosition + QuatRotateVector(RelativeQ, Pivot);
    RelativeQ = QuatProduct(Swing, RelativeQ);
    RelativePosition = FixedContact - QuatRotateVector(RelativeQ, Pivot);
}

// Records, in the same attachment frame as LocalWrist, the points the brace
// presentation turns about. A missing bone leaves the hand exactly as posed.
simulated function CaptureBraceFrame(KFSkeletalMeshComponent HandMesh, int I, vector LocalWrist,
    vector RelativePosition, quat RelativeQ)
{
    local name Pivot, Elbow;
    local quat InvActor;
    local string Side;
    BraceFrameReady[I] = 0;
    BraceApplied[I] = 0;
    BraceAngle[I] = 0;
    BraceTime[I] = -1;
    Side = I == 0 ? "Left" : "Right";
    Pivot = class'VRHandRolePose'.static.FingerBone(I, 2, 1);
    Elbow = name(Side $ "ForeArm_1stP");
    if (HandMesh.MatchRefBone(Elbow) < 0) Elbow = name(Side $ "ForeArmTwist1_1stP");
    if (HandMesh.MatchRefBone(Pivot) < 0 || HandMesh.MatchRefBone(Elbow) < 0) return;
    InvActor = QuatInvert(QuatFromRotator(Rotation));
    BraceWristLocal[I] = LocalWrist;
    BracePivotLocal[I] = QuatRotateVector(InvActor, HandMesh.GetBoneLocation(Pivot) - Location);
    BraceElbowLocal[I] = QuatRotateVector(InvActor, HandMesh.GetBoneLocation(Elbow) - Location);
    if (VSize(BraceElbowLocal[I] - BraceWristLocal[I]) < 1) return;
    BraceAttachPosition[I] = RelativePosition;
    BraceAttachRotation[I] = RelativeQ;
    BraceFrameReady[I] = 1;
}

// Pistol bracing only, and never in replays (their grip checks measure the
// authored contact). The swing is recomputed from the head every frame and
// smoothed, so recoil and head motion cannot make the glove jitter; a fresh
// attachment starts already swung.
simulated function PresentBracedSupport(KFWeapon W, int I)
{
    local KFSkeletalMeshComponent HandMesh;
    local quat BoneQ, FrameQ, OffsetQ;
    local vector Pivot, Forearm, ToHead, OffsetT;
    local float Target, DeltaTime;
    HandMesh = AttachedHands[I];
    if (HandMesh == None || AttachedHandBones[I] == '' || BraceFrameReady[I] == 0) return;
    // Presenters copy the root bridge's head position but not its tracking flag.
    if ((RootBridge != None ? RootBridge.NativeHeadTracked == 0 : NativeHeadTracked == 0)
        || !WeaponProfiles[ActiveProfile].bPistolBrace || WeaponProfiles[ActiveProfile].bForegripSupport)
    {
        if (BraceApplied[I] != 0)
        {
            HandMesh.SetRotation(rot(0,0,0));
            HandMesh.SetTranslation(vect(0,0,0));
            BraceApplied[I] = 0;
        }
        BraceAngle[I] = 0;
        return;
    }
    BoneQ = W.MySkelMesh.GetBoneQuaternion(AttachedHandBones[I]);
    FrameQ = QuatProduct(BoneQ, BraceAttachRotation[I]);
    Pivot = W.MySkelMesh.GetBoneLocation(AttachedHandBones[I])
        + QuatRotateVector(BoneQ, BraceAttachPosition[I]) + QuatRotateVector(FrameQ, BracePivotLocal[I]);
    Forearm = QuatRotateVector(FrameQ, BraceElbowLocal[I] - BraceWristLocal[I]);
    ToHead = HeadPosition - Pivot;
    Target = class'VRPistolBracePresentation'.static.TargetCorrection(Forearm, ToHead,
        BraceFaceClearance, BraceMaxCorrection);
    if (BraceTime[I] < 0) BraceAngle[I] = Target;
    else
    {
        DeltaTime = FClamp(WorldInfo.RealTimeSeconds - BraceTime[I], 0, 0.1);
        BraceAngle[I] += (Target - BraceAngle[I]) * (1 - Exp(-DeltaTime / FMax(BraceSmoothTime, 0.01)));
    }
    BraceTime[I] = WorldInfo.RealTimeSeconds;
    if (BraceAngle[I] < 0.05)
    {
        if (BraceApplied[I] != 0)
        {
            HandMesh.SetRotation(rot(0,0,0));
            HandMesh.SetTranslation(vect(0,0,0));
            BraceApplied[I] = 0;
        }
        return;
    }
    class'VRPistolBracePresentation'.static.SolveOffset(FrameQ,
        class'VRPistolBracePresentation'.static.CorrectionAxis(Forearm, ToHead),
        BraceAngle[I], BracePivotLocal[I], OffsetQ, OffsetT);
    HandMesh.SetRotation(QuatToRotator(OffsetQ));
    HandMesh.SetTranslation(OffsetT);
    BraceApplied[I] = 1;
}

// Transform both points through the live bone, including component/actor
// scale and the quantized placement actually used by the visible weapon.
simulated function GetSightLine(KFWeapon W, quat BoreWorldQ, out vector SightStart, out vector SightDirection)
{
    local vector SightEnd;
    local rotator UnusedRotation;

    if (SightLinePolicy == 1)
    {
        SightStart = FireLocation;
        SightDirection = QuatRotateVector(BoreWorldQ, vect(1,0,0));
        return;
    }
    // The private scope renders from this exact lens pose. Share its ray so
    // convergence follows the displayed reticle, including moving sight bones.
    if (M14Scope != None && M14Scope.GetLensPose(SightStart, UnusedRotation))
    {
        SightDirection = vector(UnusedRotation);
        return;
    }
    if (bMeasuredSightLine)
    {
        W.MySkelMesh.TransformFromBoneSpace(MeasuredSightBone,
            MeasuredSightOrigin, rot(0,0,0), SightStart, UnusedRotation);
        if (SightLinePolicy == 2)
        {
            SightDirection = QuatRotateVector(BoreWorldQ, vect(1,0,0));
            return;
        }
        W.MySkelMesh.TransformFromBoneSpace(MeasuredSightBone,
            // A long baseline retains shallow sight angles when large world
            // coordinates are rounded to the engine's single-precision vectors.
            MeasuredSightOrigin + MeasuredSightDirection * 2000.0, rot(0,0,0), SightEnd, UnusedRotation);
        SightDirection = Normal(SightEnd - SightStart);
        return;
    }
    // Unknown future profiles retain literal aim rather than acquiring a
    // fabricated sight height. Stock sight policies are explicit in the catalog.
    SightDirection = QuatRotateVector(BoreWorldQ, vect(1,0,0));
    SightStart = FireLocation;
}

// Both settings use the same sight line and the actual, wall-safe shot origin.
// The fixed zero is a plane 20m ahead of the muzzle along the sight direction.
// Point aim traces that line, with a 1m minimum and a 50m open-sky distance.
// Stock adjusted aim adds ItemRecoil back exactly once after this publication.
simulated function ApplySightAim(KFWeapon W, quat BoreWorldQ, rotator ItemRecoil)
{
    local vector Forward, SightStart, SightDirection, HitPos, HitNormal, AimPoint;
    local float MuzzleAlong, Along;

    GetSightLine(W, BoreWorldQ, SightStart, SightDirection);
    Forward = QuatRotateVector(BoreWorldQ, vect(1,0,0));
    MuzzleAlong = (FireLocation - SightStart) dot SightDirection;
    Along = 2000.0;
    if (bSightPointAim)
    {
        Along = 5000.0;
        // The pawn trace ignores its own cylinder around the held gun.
        if (Human.Trace(HitPos, HitNormal,
            SightStart + SightDirection * (MuzzleAlong + Along), SightStart, true) != None)
            Along = FMax((HitPos - FireLocation) dot SightDirection, 100.0);
    }
    AimPoint = SightStart + SightDirection * (MuzzleAlong + Along);
    FireRotation = QuatToRotator(QuatProduct(QuatFindBetween(Forward, Normal(AimPoint - FireLocation)),
        BoreWorldQ)) - ItemRecoil;
    // An opened barrel is an optical attachment, independent of the shot
    // correction computed at the receiver. Do not steer it back to the sights.
    if (bSightPointAim && !HasOpenOpticalBarrel(W))
        LaserMuzzleRotation = rotator(AimPoint - LaserMuzzleLocation);
}

simulated function bool HasOpenOpticalBarrel(KFWeapon W)
{
    local VRHandsBridge B;
    local VRBreakAction Action;
    B = RootBridge != None ? RootBridge : self;
    if (B.HandInventory == None || B.HandInventory.Input == None
        || B.HandInventory.Input.Reloads == None) return false;
    Action = B.HandInventory.Input.Reloads.BreakAction;
    return Action != None && Action.Gun == W && Action.Amount > 0.001
        && (KFWeap_Shotgun_DoubleBarrel(W) != None || KFWeap_Shotgun_ElephantGun(W) != None);
}

// Called after KFWeapon.SetPosition by the native script hook. The game has
// already processed visibility/attachment and its animation state normally.
// Melee roadmap item 3: the visible weapon follows the tracked grip with
// mass-scaled lag (VRWeightFollower). Melee weapons only; firearms, melee guns
// stay exactly tracked; gauntlets add only their per-contact rebound below.
// Target/DesiredQ are the root placement.
// Item 14: B&S drives held items through a joint, so a blade meets a wall and
// stops while the hand's target goes on. Here the follower's target is pushed
// back out of world geometry along the surface normal until the head capsule
// (both head ends, padded by MeleeRadius) sits on the surface; sideways
// motion slides along it. Zeds are not obstacles: the swing cuts through.
// The visible hands follow the weapon's grip bones, so they stop with it.
// One step of a sliding contact: Travel uu this frame over Delta seconds.
// Ticks on the holding hands every RubPeriod uu, stronger with speed.
simulated function RubTexture(int Mask, float Travel, float Delta, out float Accum)
{
    local VRHandsBridge Root;
    local float Speed;
    Root = RootBridge != None ? RootBridge : self;
    if (Root.UseLegacyMelee(Root.bLegacyMeleeRubbing) || !(Delta > 0) || !(Travel >= 0) || Travel > 40) return;
    Speed = Travel / Delta;
    if (Speed < RubMinSpeed) return;
    Accum += Travel;
    if (Accum < RubPeriod) return;
    Accum = FMin(Accum - RubPeriod, RubPeriod);
    Root.QueueHandHaptic(Mask, RubIntensity * FClamp((Speed - RubMinSpeed) / (RubMaxSpeed - RubMinSpeed), 0.25, 1.0), 0.012);
}

simulated function StopMeleeAtWorld(KFWeapon W, out vector Grip, quat DesiredQ, int SupportHand)
{
    local vector Ends[2], Point, Dir, HitLocation, HitNormal, Push;
    local float Radius, Depth, Best;
    local int I, Mask;
    local Actor Wall;
    MeleeHeadEnds(W, Ends[0], Ends[1]);
    Radius = WeaponProfiles[ActiveProfile].MeleeRadius;
    for (I = 0; I < 2; ++I)
    {
        Point = Grip + QuatRotateVector(DesiredQ, Ends[I] - PrimaryGrip) + Push;
        Dir = Point - (Grip + Push);
        if (VSizeSq(Dir) < 1) continue;
        Dir = Normal(Dir);
        Wall = Trace(HitLocation, HitNormal, Point + Dir * Radius, Grip + Push, false);
        if (Wall == None || KFPawn(Wall) != None) continue;
        Depth = ((HitLocation - Point) dot HitNormal) + Radius;
        if (Depth > 0)
        {
            Push += HitNormal * Depth;
            Best = FMax(Best, Depth);
        }
    }
    Grip += Push;
    if (Best > 0.5)
    {
        Point = Grip + QuatRotateVector(DesiredQ, (Ends[0] + Ends[1]) * 0.5 - PrimaryGrip);
        Mask = 1 << WeaponHand;
        if (SupportHand >= 0) Mask = Mask | (1 << SupportHand);
        if (bWallRubbing)
        {
            Dir = Point - WallRubPoint;
            if (VSizeSq(Push) > 0.0001) Dir -= Normal(Push) * (Dir dot Normal(Push));
            RubTexture(Mask, VSize(Dir), WorldInfo.DeltaSeconds / FMax(WorldInfo.TimeDilation, 0.01), WallRubTravel);
        }
        WallRubPoint = Point;
        bWallRubbing = true;
    }
    else bWallRubbing = false;
    if (Best > 0.5 && !bMeleeWallContact)
    {
        // B&S plays its collision clip on contact; one soft tick on each holding hand.
        Mask = 1 << WeaponHand;
        if (SupportHand >= 0) Mask = Mask | (1 << SupportHand);
        (RootBridge != None ? RootBridge : self).QueueHandHaptic(Mask, 0.45, 0.04);
    }
    bMeleeWallContact = Best > 0.5;
}

simulated function ApplyMeleeWeight(KFWeapon W, out vector Target, out quat DesiredQ, int SupportHand)
{
    local VRHandsBridge Root;
    local VRMeleeTraits.VRMeleeTrait Trait;
    local vector Grip, Head, TrackedGrip, RawGrip, HeadStart, HeadEnd;
    local quat OutQ, TrackedQ, RawQ;
    local bool bTwoHanded;
    local int Damage;
    local float Kick;
    Root = RootBridge != None ? RootBridge : self;
    // Melee spec G9: a blocked hit shoves the weapon, for every VR player.
    if (PhysicalMelee != None && PhysicalMelee.Weapon == W) PhysicalMelee.ApplyGuardShove(Target);
    RawGrip = Target + QuatRotateVector(DesiredQ, PrimaryGrip);
    RawQ = DesiredQ;
    if (Root.UseLegacyMelee(Root.bLegacyMeleeWeight) || ActiveProfile < 0 || ActiveProfile >= WeaponProfiles.Length
        || !WeaponProfiles[ActiveProfile].bPhysicalMelee || WeaponProfiles[ActiveProfile].bFirearm
        || WeaponProfiles[ActiveProfile].bPhysicalDualGauntlets || IsWeaponReadying(W) || bReadyPoseSettling
        || !class'VRMeleeTraits'.static.Find(W, Trait) || Trait.Mass <= 0)
    {
        if (WeightFollower != None) WeightFollower.Reset();
        if (!ExperimentalInteractionsEnabled())
        {
            bMeleeWallContact = false; WallRubTravel = 0;
            WeaponBlockResponseUntil = 0;
        }
        // Item 8: a stuck bayonet (Mosin) pins without the weight follower.
        if (PhysicalMelee != None && PhysicalMelee.bStuck && ActiveProfile >= 0 && ActiveProfile < WeaponProfiles.Length
            && WeaponProfiles[ActiveProfile].bPhysicalMelee)
        {
            bTwoHanded = SupportHand >= 0 && SupportHand <= 1 && Hands[SupportHand].SupportOwner == WeaponHand;
            TrackedGrip = Target + QuatRotateVector(DesiredQ, PrimaryGrip);
            if (PhysicalMelee.PinStab(TrackedGrip, DesiredQ, PrimaryGrip,
                (1 << WeaponHand) | (bTwoHanded ? (1 << SupportHand) : 0), Grip, OutQ))
            {
                DesiredQ = OutQ;
                Target = Grip - QuatRotateVector(DesiredQ, PrimaryGrip);
            }
        }
        UpdateGhostHand(W, RawGrip, RawQ, Target + QuatRotateVector(DesiredQ, PrimaryGrip), DesiredQ);
        return;
    }
    if (WeightFollower == None) WeightFollower = new(self) class'VRWeightFollower';
    Grip = Target + QuatRotateVector(DesiredQ, PrimaryGrip);
    MeleeHeadEnds(W, HeadStart, HeadEnd);
    Head = (HeadStart + HeadEnd) * 0.5;
    bTwoHanded = SupportHand >= 0 && SupportHand <= 1 && Hands[SupportHand].SupportOwner == WeaponHand;
    // Item 20: a Zed's blow knocks the visible weapon off line; the follower's
    // spring brings it back. Blocked blows kick half as hard.
    Damage = WeightFollower.TakeBlow(Human);
    // Item 1: B&S plays the hit clip on every hand holding the struck item, so
    // a blow caught on the guard buzzes the hands holding the weapon.
    if (Damage > 0 && W.IsInState('MeleeBlocking') && Root.HandInventory != None
        && Root.HandInventory.HapticClips != None && Root.HandInventory.HapticClips.Enabled())
        Root.HandInventory.HapticClips.Play((1 << WeaponHand) | (bTwoHanded ? (1 << SupportHand) : 0), 0.6);
    if (Damage > 0 && !Root.UseLegacyMelee(Root.bLegacyMeleeHitReaction))
    {
        Kick = FMin(Damage * WeightFollower.HitKickPerDamage, WeightFollower.HitKickMax) / Trait.Mass;
        if (W.IsInState('MeleeBlocking')) Kick *= WeightFollower.BlockedKickScale;
        WeightFollower.AddImpulse(Normal(Human.HitFxInfo.EncodedHitDirection) * Kick,
            QuatRotateVector(DesiredQ, Head - PrimaryGrip));
    }
    if (!Root.UseLegacyMelee(Root.bLegacyMeleeWallStop)) StopMeleeAtWorld(W, Grip, DesiredQ, bTwoHanded ? SupportHand : -1);
    TrackedGrip = Grip; TrackedQ = DesiredQ;
    WeightFollower.Follow(W, WorldInfo.RealTimeSeconds, Trait.Mass, VSize(Head - PrimaryGrip), bTwoHanded,
        Grip, DesiredQ, Grip, OutQ);
    // Item 8 stage A: a stuck blade replaces the followed pose; the follower
    // carries on from the pinned pose once it pulls free.
    if (PhysicalMelee != None && PhysicalMelee.bStuck
        && PhysicalMelee.PinStab(TrackedGrip, TrackedQ, PrimaryGrip,
            (1 << WeaponHand) | (bTwoHanded ? (1 << SupportHand) : 0), Grip, OutQ))
    {
        WeightFollower.VisualGrip = Grip / WeightFollower.UUPerMetre;
        WeightFollower.VisualQ = OutQ;
        WeightFollower.GripVelocity = vect(0,0,0);
        WeightFollower.AngularVelocity = vect(0,0,0);
    }
    DesiredQ = OutQ;
    Target = Grip - QuatRotateVector(DesiredQ, PrimaryGrip);
    UpdateGhostHand(W, RawGrip, RawQ, Grip, DesiredQ);
}

// Item 14 ghost hand: while a wall or a stuck blade holds the visible weapon
// away from the controller, a faint copy of the gripping hand shows where the
// real hand is. It mirrors the bound hand's pose (SetParentAnimComponent) in
// the tracked weapon frame, drawn with the Stalker's cloak material over the
// glove's own textures, faded in and out. Local presentation only.
simulated function UpdateGhostHand(KFWeapon W, vector RawGrip, quat RawQ, vector VisualGrip, quat VisualQ)
{
    local VRHandsBridge Root;
    local VRInteractiveReload Reloads;
    local vector BoneInRoot, HandInRoot, RawRoot;
    local quat RootQ, BoneQ, HandQInRoot, Flip;
    local name RootBone, Bone;
    local float Angle, Target;
    local vector Axis;
    local int I;
    Root = RootBridge != None ? RootBridge : self;
    I = WeaponHand;
    if (Root.HandInventory != None && Root.HandInventory.Input != None)
        Reloads = Root.HandInventory.Input.Reloads;
    // An operated bolt already owns the hand presentation. A wall-contact
    // ghost during that stroke creates a third hand, especially on the Mosin.
    if (Reloads != None && ((Reloads.ManualAction != None && Reloads.ManualAction.Gun == W
            && Reloads.ManualAction.bEngaged)
        || (Reloads.BreakAction != None && Reloads.BreakAction.Gun == W
            && Reloads.BreakAction.OwnsHand(Reloads.BreakAction.OffHand()))))
    {
        GhostAlpha = 0;
        if (GhostHand != None) GhostHand.SetHidden(true);
        return;
    }
    if (!ExperimentalInteractionsEnabled())
    {
        GhostAlpha = 0;
        if (GhostHand != None) GhostHand.SetHidden(true);
        return;
    }
    Angle = class'VRWeightFollower'.static.QuatAngle(QuatProduct(RawQ, QuatInvert(VisualQ)), Axis);
    Target = (!Root.UseLegacyMelee(Root.bLegacyMeleeGhostHand) && I >= 0 && I <= 1 && AttachedHands[I] != None && W != None && W.MySkelMesh != None
        && (bMeleeWallContact || (PhysicalMelee != None && PhysicalMelee.bStuck))
        && (VSize(RawGrip - VisualGrip) > GhostMinGap || Angle > GhostMinAngle * Pi / 180)) ? 1.0 : 0.0;
    GhostAlpha += (Target - GhostAlpha) * FClamp(WorldInfo.DeltaSeconds / FMax(WorldInfo.TimeDilation, 0.01) * GhostFadeRate, 0, 1);
    if (GhostAlpha < 0.02 || I < 0 || I > 1 || AttachedHands[I] == None || W == None || W.MySkelMesh == None)
    {
        if (GhostHand != None && !GhostHand.HiddenGame) GhostHand.SetHidden(true);
        return;
    }
    if (GhostMaterial == None)
    {
        GhostMaterial = new(self) class'MaterialInstanceConstant';
        GhostMaterial.SetParent(MaterialInstanceConstant(DynamicLoadObject("ZED_Stalker_MAT.ZED_Stalker_MAT", class'MaterialInstanceConstant', true)));
        GhostMaterial.SetTextureParameterValue('Tex2D_Diffuse', Texture2D(DynamicLoadObject("KF2VRHands.VRHorzineHands_D", class'Texture2D', true)));
        GhostMaterial.SetTextureParameterValue('Tex2D_Normal', Texture2D(DynamicLoadObject("KF2VRHands.VRHorzineHands_N", class'Texture2D', true)));
        GhostMaterial.SetTextureParameterValue('Tex2d_Spec', Texture2D(DynamicLoadObject("KF2VRHands.VRHorzineHands_S", class'Texture2D', true)));
        GhostMaterial.SetTextureParameterValue('Tex2D_SSS', Texture2D'EngineResources.Black');
        GhostMaterial.SetTextureParameterValue('Tex2d_Mask', Texture2D'EngineResources.Black');
        GhostMaterial.SetTextureParameterValue('Tex2D_alpha', Texture2D'EngineResources.WhiteSquareTexture');
    }
    if (GhostMaterial.Parent == None) return;
    if (GhostHand == None)
    {
        GhostHand = new(self) class'KFSkeletalMeshComponent';
        GhostHand.bUseAsOccluder = false;
        GhostHand.SetSkeletalMesh(FloatingHandsMesh);
        class'VRHandBounds'.static.Apply(GhostHand);
        GhostHand.SetMaterial(0, GhostMaterial);
        GhostHand.CastShadow = false;
        GhostHand.bCastDynamicShadow = false;
        GhostHand.bUpdateSkelWhenNotRendered = true;
        GhostHand.SetLightingChannels(Arms.LightingChannels);
        UseWorldRendering(GhostHand);
        AttachComponent(GhostHand);
        GhostHand.SetAbsolute(true, true, true);
    }
    if (GhostHand.ParentAnimComponent != AttachedHands[I]) GhostHand.SetParentAnimComponent(AttachedHands[I]);
    // The bound hand's frame in root-bone space, carried into the tracked
    // weapon frame (the weapon root sits at grip - rotation * PrimaryGrip).
    RootBone = WeaponProfiles[ActiveProfile].RootBone;
    Bone = AttachedHandBones[I];
    RootQ = W.MySkelMesh.GetBoneQuaternion(RootBone);
    BoneQ = W.MySkelMesh.GetBoneQuaternion(Bone);
    BoneInRoot = QuatRotateVector(QuatInvert(RootQ), W.MySkelMesh.GetBoneLocation(Bone) - W.MySkelMesh.GetBoneLocation(RootBone));
    Flip = QuatProduct(QuatInvert(RootQ), BoneQ);
    HandInRoot = BoneInRoot + QuatRotateVector(Flip, AttachedRelative[I]);
    HandQInRoot = QuatProduct(Flip, QuatFromRotator(AttachedRotation[I]));
    RawRoot = RawGrip - QuatRotateVector(RawQ, PrimaryGrip);
    GhostHand.SetTranslation(RawRoot + QuatRotateVector(RawQ, HandInRoot));
    GhostHand.SetRotation(QuatToRotator(QuatProduct(RawQ, HandQInRoot)));
    GhostMaterial.SetScalarParameterValue('Transparency', GhostVisibility * GhostAlpha);
    if (GhostHand.HiddenGame) GhostHand.SetHidden(false);
}

simulated function PlaceWeapon()
{
    local KFWeapon W;
    local KFSkeletalMeshComponent M;
    local vector RootPos, HandPos, Target, Up, Forward, HitPos, HitNormal, SecondMuzzle;
    local quat RootQ, HandQ, DesiredQ, ActorQ, RelativeQ, PrimaryGripQ;
    local quat TwoHandAimQ, SmoothedCorrectionQ, BoreQ;
    local rotator DesiredRot, MuzzleRotation, ItemRecoil;
    local int I, SupportHand, AuthoredPrimaryHand, RiotShieldHand, ShotCount;
    local bool bOffhandGauntletVisible, bCaptureSupportAim, bSupportAimValid;
    local VRHandsBridge AimRoot;
    local VRManualAction ManualCycle;
    local VRCompoundBowInput BowInput;
    local name RootBone;
    local float ReleaseElapsed, ReleaseAlpha, NowTime, KickImpulse, KickWeight, KickElapsed;
    local int FingerFrame;

    // Native reads the scene-wide request from this root bridge, not the
    // per-item presenters. Publish it before independent placement returns.
    if (RootBridge == None)
        NativeKeepWorldDepth = int(NativeDepthSupported != 0);
    if (RootBridge == None && HandInventory != None)
    {
        HandInventory.PlaceAll();
        return;
    }
    if (Human == None) return;
    W = PresentedItem != None ? PresentedItem.Item : KFWeapon(Human.Weapon);
    ItemRecoil = PresentedItem != None ? PresentedItem.RecoilBuffer : PC.WeaponBufferRotation;
    if (!Supported(W) || NativeValidMask == 0) { HideWeaponLaser(); return; }
    // Native late placement refreshes these poses after pawn movement and
    // the head-pivot turn.
    Hands[0].Position = LeftPosition;
    Hands[1].Position = RightPosition;
    Hands[0].AimRotation = ControllerAimRotation(LeftRotation, W);
    Hands[1].AimRotation = ControllerAimRotation(RightRotation, W);
    ConfigureWeapon(W);
    if (ActiveProfile < 0) { HideWeaponLaser(); return; }
    if (WeaponProfiles[ActiveProfile].bWristEquipment)
    {
        PlaceWristEquipment(W,ItemRecoil);
        return;
    }
    AuthoredPrimaryHand = AuthoredPrimaryIndex();
    UpdateReverseGrip(W);
    BoreQ = QuatFromRotator(WeaponProfiles[ActiveProfile].BoreRotation);
    if (WeaponProfiles[ActiveProfile].bPhysicalMelee) ItemRecoil = rot(0,0,0);
    EnforceWeaponMotion(W);
    if (ReloadMeshPresentation != None) ReloadMeshPresentation.Update(self, W);
    M = W.MySkelMesh;
    if (M == None || Arms == None || (NativeValidMask & (1 << WeaponHand)) == 0)
    {
        HideWeaponLaser();
        return;
    }
    // AttachWeaponTo may run after the first ConfigureWeapon call on a new
    // item. Reassert ownership whenever stock equip reattaches shared arms.
    if (Arms.ParentAnimComponent != None) Arms.SetParentAnimComponent(None);
    Arms.bTransformFromAnimParent = 0;
    if (RootBridge != None && Arms.Owner != RootBridge)
    {
        Arms.DetachFromAny();
        RootBridge.AttachComponent(Arms);
    }
    else if (RootBridge == None && Arms.Owner != self)
    {
        Arms.DetachFromAny();
        AttachComponent(Arms);
    }
    // FOV=0 gives the stock forward-lit weapon exactly the world's projection.
    // Native retains world depth for that pass, so nearby geometry occludes it.
    if (W.IsA('KFWeap_FlameBase') && FlameRendering != None) FlameRendering.Capture(W);
    if (M14Laser != None) M14Laser.Capture(W);
    if (M.FOV != 0) W.SetFOV(0);
    UpdateWorldRendering(W);
    if (M14Laser != None) M14Laser.Update(self);
    class'VRFlamePresentation'.static.Update(self, W);
    // SetPosition changes the actor before deferred component transforms run.
    // Read bones against that new transform, never a previous frame's matrix.
    M.ForceUpdate(true);
    RootBone = WeaponProfiles[ActiveProfile].RootBone;
    // Both drone first-person rigs also contain their stock remote control.
    // VR deploys the drone directly, so only that unrelated subtree is hidden.
    if (W.Class == class'KFWeap_AutoTurret' || W.Class == class'KFWeap_HRG_Warthog')
        bSentinelControllerHidden = class'VRBoneVisibility'.static.SetVisible(M, 'LW_Weapon', false)
            || bSentinelControllerHidden;
    RootPos = M.GetBoneLocation(RootBone);
    RootQ = M.GetBoneQuaternion(RootBone);
    if (!bCalibrated) { HideWeaponLaser(); return; }
    DesiredRot = Hands[WeaponHand].AimRotation;
    SupportHand = 1 - WeaponHand;
    DesiredQ = QuatFromRotator(DesiredRot);
    // Melee handles and drone devices follow the calibrated wrist.
    // Their authored device root is rotated from its sampled gripping wrist;
    // treating that root as an aim frame twists the hand.
    // Firearm/melee hybrids retain their bore-oriented presentation.
    if (((WeaponProfiles[ActiveProfile].bPhysicalMelee && !WeaponProfiles[ActiveProfile].bFirearm)
        || W.Class == class'KFWeap_AutoTurret' || W.Class == class'KFWeap_HRG_Warthog'
        || WeaponProfiles[ActiveProfile].bPrimaryWristAim)
        && FreeHandPose != None && FreeHandPose.bReady)
    {
        PrimaryGripQ = GripRotationInWeapon[AuthoredPrimaryHand];
        // Transfer the selected authored handle wrist to the opposite anatomy
        // before solving the root. Reusing the other hand's frame reverses the
        // shaft and raises its head behind the palm.
        if (WeaponHand != AuthoredPrimaryHand)
            PrimaryGripQ = class'VRHandRolePose'.static.RetargetWrist(self, AuthoredPrimaryHand, WeaponHand, PrimaryGripQ);
        DesiredQ = QuatProduct(FreeHandPose.WristRotation(WeaponHand,
            WeaponProfiles[ActiveProfile].bPrimaryWristAim ? Hands[WeaponHand].AimRotation
                : MeleeTiltRotation(WeaponHand == 0 ? LeftRotation : RightRotation, W)), QuatInvert(PrimaryGripQ));
        DesiredRot = QuatToRotator(DesiredQ);
    }
    bCaptureSupportAim = W.Class == class'KFWeap_AssaultRifle_MKB42'
        || W.Class == class'KFWeap_AssaultRifle_M16M203'
        || W.Class == class'KFWeap_AssaultRifle_FAMAS'
        || W.Class == class'KFWeap_AssaultRifle_Bullpup'
        || W.Class == class'KFWeap_SMG_MP7' || W.Class == class'KFWeap_SMG_P90';
    bSupportAimValid = true;
    if (bCaptureSupportAim)
    {
        AimRoot = RootBridge != None ? RootBridge : self;
        bSupportAimValid = (NativeValidMask & 3) == 3 && (NativeGripActiveMask & 3) == 3
            && VSizeSq(Hands[SupportHand].Position - Hands[WeaponHand].Position) > 100;
        if (!bSupportAimValid || SupportAimCalibrationEpoch != AimRoot.NativeCalibrationEpoch
            || SupportAimRoomSpaceEpoch != AimRoot.NativeRoomSpaceEpoch)
        {
            bWasTwoHandedAim = false;
            bTwoHandReleaseSmoothing = false;
            SupportAimReference = vect(0,0,0);
            SupportAimCalibrationEpoch = AimRoot.NativeCalibrationEpoch;
            SupportAimRoomSpaceEpoch = AimRoot.NativeRoomSpaceEpoch;
        }
    }
    // A pistol's support hand wraps the firing hand. Its short wrist baseline
    // cannot define a stable aim axis; primary orientation still owns the bore.
    if (bDisableSupportHandAim && WeaponProfiles[ActiveProfile].bFirearm)
    {
        // Apply the saved choice immediately, including a pending release
        // blend. Do not release the support role or discard braced recoil.
        bWasTwoHandedAim = false;
        bTwoHandReleaseSmoothing = false;
        SupportAimReference = vect(0,0,0);
    }
    else if ((!WeaponProfiles[ActiveProfile].bPistolBrace || WeaponProfiles[ActiveProfile].bForegripSupport)
        && bSupportAimValid && Hands[SupportHand].SupportOwner == WeaponHand && !IsWeaponReadying(W) && !bReadyPoseSettling)
    {
        Forward = Normal(Hands[SupportHand].Position - Hands[WeaponHand].Position);
        if (VSizeSq(Hands[SupportHand].Position - Hands[WeaponHand].Position) > 100)
        {
            // Support-hand engage Slerp over 0.025 s (AS2
            // switchToTwoHandedLerpTimeInSeconds), from whatever correction
            // is showing, so a regrab during the release blend cannot jump.
            if (!bWasTwoHandedAim || (bCaptureSupportAim && (SupportAimPrimaryHand != WeaponHand
                || VSizeSq(SupportAimReference) < 0.9)))
            {
                TwoHandEngageFromQ = QuatFromRotator(rot(0,0,0));
                ReleaseElapsed = WorldInfo.RealTimeSeconds - TwoHandReleaseTime;
                if (bTwoHandReleaseSmoothing && ReleaseElapsed >= 0.0 && ReleaseElapsed < 0.10)
                    TwoHandEngageFromQ = QuatSlerp(TwoHandEngageFromQ, LastTwoHandCorrectionQ, 1.0 - ReleaseElapsed / 0.10, true);
                bTwoHandReleaseSmoothing = false;
                TwoHandEngageTime = WorldInfo.RealTimeSeconds;
                if (bCaptureSupportAim)
                {
                    // A permissive acquisition sphere is not an authored wrist
                    // direction. Preserve the visible orientation at admission,
                    // then steer by changes in the tracked span. A quick regrab
                    // includes the still-visible release correction, including
                    // its roll, rather than decaying back to primary-only aim.
                    SupportAimBaseQ = QuatProduct(QuatProduct(QuatInvert(DesiredQ), TwoHandEngageFromQ), DesiredQ);
                    SupportAimReference = QuatRotateVector(QuatInvert(QuatProduct(DesiredQ, SupportAimBaseQ)), Forward);
                    SupportAimPrimaryHand = WeaponHand;
                }
            }
            if (bCaptureSupportAim)
            {
                Up = QuatRotateVector(QuatProduct(DesiredQ, SupportAimBaseQ), SupportAimReference);
                TwoHandAimQ = QuatProduct(QuatFindBetween(Up, Forward),
                    QuatProduct(QuatProduct(DesiredQ, SupportAimBaseQ), QuatInvert(DesiredQ)));
            }
            else
            {
                if (WeaponProfiles[ActiveProfile].bTwoHandBoreAim)
                    Up = QuatRotateVector(DesiredQ, vect(1,0,0));
                else
                    Up = QuatRotateVector(DesiredQ, QuatRotateVector(QuatInvert(BoreQ), Normal(SupportGrip - PrimaryGrip)));
                TwoHandAimQ = QuatFindBetween(Up, Forward);
            }
            ReleaseElapsed = WorldInfo.RealTimeSeconds - TwoHandEngageTime;
            if (ReleaseElapsed >= 0.0 && ReleaseElapsed < 0.025)
                TwoHandAimQ = QuatSlerp(TwoHandEngageFromQ, TwoHandAimQ, ReleaseElapsed / 0.025, true);
            DesiredQ = QuatProduct(TwoHandAimQ, DesiredQ);
            DesiredRot = QuatToRotator(DesiredQ);
            LastTwoHandCorrectionQ = TwoHandAimQ;
            bWasTwoHandedAim = true;
        }
    }
    else
    {
        SupportAimReference = vect(0,0,0);
        // Support-hand release Slerp: smooth two-hand grip break over ~0.10s (AS2 feel).
        if (bWasTwoHandedAim)
        {
            bWasTwoHandedAim = false;
            bTwoHandReleaseSmoothing = true;
            TwoHandReleaseTime = WorldInfo.RealTimeSeconds;
        }
        if (bTwoHandReleaseSmoothing)
        {
            ReleaseElapsed = WorldInfo.RealTimeSeconds - TwoHandReleaseTime;
            if (ReleaseElapsed >= 0.0 && ReleaseElapsed < 0.10)
            {
                ReleaseAlpha = 1.0 - (ReleaseElapsed / 0.10);
                SmoothedCorrectionQ = QuatSlerp(QuatFromRotator(rot(0,0,0)), LastTwoHandCorrectionQ, ReleaseAlpha, true);
                DesiredQ = QuatProduct(SmoothedCorrectionQ, DesiredQ);
                DesiredRot = QuatToRotator(DesiredQ);
            }
            else
            {
                bTwoHandReleaseSmoothing = false;
            }
        }
    }
    if (RootBridge != None && RootBridge.HandInventory != None && RootBridge.HandInventory.Input != None)
        BowInput = RootBridge.HandInventory.Input.Bow;
    if (BowInput != None && BowInput.Aim(self, DesiredQ))
    { DesiredRot = QuatToRotator(DesiredQ); bTwoHandReleaseSmoothing = false; }
    DesiredRot += ItemRecoil;
    DesiredQ = QuatFromRotator(DesiredRot);

    // Hand-space recoil kick (AS2 feel). The shot is the trigger: the stock
    // recoil buffer ramps toward each shot's pitch over RecoilRate (45-90 ms),
    // so a per-frame pitch delta scaled with frame time and never crossed the
    // old 80-unit gate on light guns at 90 fps. Each new FlashCount adds one
    // impulse sized from the gun's stock recoil on the same log curve as the
    // shot haptics (MP7 about 0.8 cm, 9mm 1.9, Deagle 2.9, M99 4.0), halved
    // while braced, applied over 45 ms and recovered over 0.15-0.6 s so a
    // heavy gun settles slower than a pistol. The tracked hand never moves.
    NowTime = WorldInfo.RealTimeSeconds;
    ShotCount = PresentedItem != None ? int(PresentedItem.NativeFlashCount) : int(Human.FlashCount);
    if (ShotCount != LastKickShotCount)
    {
        if (LastKickShotCount >= 0 && ShotCount != 0 && WeaponProfiles[ActiveProfile].bFirearm)
        {
            KickWeight = FClamp(float(W.minRecoilPitch + W.maxRecoilPitch) * 0.5, 50.0, 1200.0);
            KickWeight = Loge(KickWeight / 50.0) / Loge(24.0);
            KickImpulse = 0.8 + 3.2 * KickWeight;
            if (Hands[SupportHand].SupportOwner == WeaponHand) KickImpulse *= 0.5;
            RecoilKickFrom = RecoilKick;
            RecoilKickPeak = FMin(RecoilKick + KickImpulse, 5.0);
            RecoilKickStart = NowTime;
            RecoilKickRecover = 0.15 + 0.45 * KickWeight;
        }
        LastKickShotCount = ShotCount;
    }
    if (RecoilKickPeak > 0.0)
    {
        KickElapsed = FMax(NowTime - RecoilKickStart, 0.0);
        if (KickElapsed < 0.045) RecoilKick = Lerp(RecoilKickFrom, RecoilKickPeak, KickElapsed / 0.045);
        else RecoilKick = RecoilKickPeak * Exp(-(KickElapsed - 0.045) * 2.3 / FMax(RecoilKickRecover, 0.05));
        if (RecoilKick < 0.02) { RecoilKick = 0.0; RecoilKickPeak = 0.0; }
    }
    else RecoilKick = 0.0;

    // Tracking, bracing and recoil above describe the bore. Solve the authored
    // root frame before applying action motion and anchoring its grip.
    DesiredQ = QuatProduct(DesiredQ, QuatInvert(BoreQ));
    // Reverse grip: the weapon turns in the hands, after any two-hand aim.
    if (ReversePhase != 0) DesiredQ = QuatProduct(DesiredQ, ReverseQ);

    // The first Idle/fire pose may still blend from the outgoing ready pose.
    // Do not briefly reintroduce that pose's large arm offset after the timer.
    // An orphaned cache reports a settled blend because nothing advances it.
    // That is not evidence the incoming pose has finished arriving.
    if (IsWeaponReadying(W)) bReadyPoseSettling = true;
    else if (W.WeaponAnimSeqNode != None && W.WeaponAnimSeqNode.BlendTimeToGo <= 0
        && !HasStaleWeaponAnimNode(W)) bReadyPoseSettling = false;
    HoldIdleThroughSprint(W);
    // Firing can interrupt sprint before its outro returns to Idle. The new
    // action still contains cached sprint bones during its incoming tween.
    if (IsPassiveWeaponAnimation(W) && !IsIdleWeaponAnimation(W)) bSprintPoseSettling = true;
    else if (W.WeaponAnimSeqNode != None && W.WeaponAnimSeqNode.BlendTimeToGo <= 0) bSprintPoseSettling = false;
    // Ready/equip and passive idle/sprint never displace the tracked gun.
    // Deliberate actions retain authored rotation and articulated part motion.
    // Discard root translation: desktop reload/fire choreography must not pull
    // the primary grip away from the tracked controller. Sample component space
    // so the animation stays independent of tracking and locomotion.
    // A physical reload is the exception: the hands turn the gun, so the
    // stock reload choreography does not.
    if (!WeaponProfiles[ActiveProfile].bPhysicalMelee && !IsWeaponReadying(W) && !bReadyPoseSettling
        && !bSprintPoseSettling && !IsPassiveWeaponAnimation(W) && !IsSelfHealAnimation(W)
        && !IsHuskChargeAnimation(W)
        && !InteractiveReloadHolds(W))
    {
        DesiredQ = QuatProduct(DesiredQ, QuatProduct(QuatInvert(IdleRootRotation), M.GetBoneQuaternion(RootBone, 1)));
    }
    // Anchor AFTER all rotations, including recoil and action animation, so
    // they pivot around the held grip instead of swinging that grip away.
    Target = Hands[WeaponHand].Position - QuatRotateVector(DesiredQ, ReversedGripPoint(PrimaryGrip));
    if (VRWeaponPresenter(self) != None && VRWeaponPresenter(self).ForegripCarryRoot(Target, DesiredQ)) RecoilKick = 0;
    if(ExperimentalInteractionsEnabled() && WeaponBlockResponseUntil>WorldInfo.RealTimeSeconds)
        Target+=WeaponBlockResponse*Square(FClamp((WeaponBlockResponseUntil-WorldInfo.RealTimeSeconds)/0.12,0,1));
    if (RecoilKick > 0.0)
    {
        Target -= QuatRotateVector(QuatProduct(DesiredQ, BoreQ), vect(1,0,0)) * RecoilKick;
    }
    if (RootBridge != None && RootBridge.HandInventory != None
        && RootBridge.HandInventory.Input != None && RootBridge.HandInventory.Input.Reloads != None)
    {
        ManualCycle = RootBridge.HandInventory.Input.Reloads.ManualAction;
        if (!RootBridge.HandInventory.Input.Reloads.PrimaryLeverRoot(W, Target, DesiredQ)
            && ManualCycle != None) ManualCycle.PrimaryRoot(W, Target, DesiredQ);
    }
    if (RootBridge != None && RootBridge.HandInventory != None && RootBridge.HandInventory.WorldDrops != None)
        RootBridge.HandInventory.WorldDrops.AdjustConfirmedCatchRoot(W, Target, DesiredQ);
    // Stock adjusted aim adds the recoil buffer. Include the visible animation
    // in its input while leaving that stock recoil addition exactly once.
    FireRotation = QuatToRotator(QuatProduct(DesiredQ, BoreQ)) - ItemRecoil;
    ApplyMeleeWeight(W, Target, DesiredQ, SupportHand);
    if (PhysicalMelee != None && WeaponProfiles[ActiveProfile].bPhysicalDualGauntlets)
        PhysicalMelee.ApplyGauntletContact(WeaponHand, Target);
    ActorQ = QuatFromRotator(W.Rotation);
    RelativeQ = QuatProduct(QuatInvert(ActorQ), RootQ);
    HandPos = QuatRotateVector(QuatInvert(ActorQ), RootPos - W.Location);
    ActorQ = QuatProduct(DesiredQ, QuatInvert(RelativeQ));
    W.SetRotation(QuatToRotator(ActorQ));
    // Position with the quantized rotation the actor actually uses.
    W.SetLocation(Target - QuatRotateVector(QuatFromRotator(W.Rotation), HandPos));
    M.ForceUpdate(true);
    // The Riot Shield, Bone Crusher shield and left gauntlets ride the tracked
    // off hand, not the right hand's animation.
    if (RiotShield != None)
    {
        RiotShieldHand = SupportHand;
        if (WeaponProfiles[ActiveProfile].bPhysicalDualGauntlets)
        {
            // LW_Weapon is a real second held object. Hide it whenever that
            // controller is explicitly opened or has another interaction; a
            // suspended control alone leaves its stock gauntlet floating.
            bOffhandGauntletVisible = VRWeaponPresenter(self) != None
                && VRWeaponPresenter(self).bOffhandGauntletEnabled && PresentedItem != None
                && RootBridge != None && RootBridge.HandInventory != None
                && RootBridge.HandInventory.CanStrikeGauntlet(PresentedItem, SupportHand);
            if (!bOffhandGauntletVisible)
            {
                RiotShield.Suspend();
                class'VRBoneVisibility'.static.SetVisible(M, 'LW_Weapon', false);
            }
            else
            {
                class'VRBoneVisibility'.static.SetVisible(M, 'LW_Weapon', true);
                RiotShield.Update(self, W, (NativeValidMask & (1 << RiotShieldHand)) != 0 ? RiotShieldHand : -1);
            }
        }
        else if (W.Class==class'KFWeap_SMG_G18' && PresentedItem!=None)
        {
            RiotShieldHand=PresentedItem.SupportHand;
            class'VRBoneVisibility'.static.SetVisible(M,'RW_Weapon',PresentedItem.PrimaryHand>=0);
            RiotShield.Update(self,W,(RiotShieldHand>=0 && (NativeValidMask & NativeGripActiveMask & (1<<RiotShieldHand))!=0) ? RiotShieldHand : -1);
            class'VRBoneVisibility'.static.SetVisible(M,'LW_Weapon',RiotShieldHand>=0 && RiotShield.bCalibrated
                && RiotShield.Control!=None && RiotShield.Control.ControlStrength>0
                && (NativeValidMask & NativeGripActiveMask & (1<<RiotShieldHand))!=0);
        }
        else RiotShield.Update(self, W, (RiotShieldHand >= 0 && (NativeValidMask & (1 << RiotShieldHand)) != 0) ? RiotShieldHand : -1);
    }
    FireLocation = Target + QuatRotateVector(DesiredQ, vect(20,0,6));
    MuzzleRotation = QuatToRotator(M.GetBoneQuaternion(RootBone));
    if (WeaponProfiles[ActiveProfile].MuzzleSocket != '')
    {
        if (!M.GetSocketWorldLocationAndRotation(WeaponProfiles[ActiveProfile].MuzzleSocket, FireLocation, MuzzleRotation))
        {
            NativeWeaponReady = 0;
            NativeControlsEnabled = 0;
            ReleaseControls();
            HideWeaponLaser();
            return;
        }
        if (WeaponProfiles[ActiveProfile].SecondaryMuzzleSocket != '')
        {
            if (!M.GetSocketWorldLocationAndRotation(WeaponProfiles[ActiveProfile].SecondaryMuzzleSocket, SecondMuzzle))
            {
                NativeWeaponReady = 0;
                NativeControlsEnabled = 0;
                ReleaseControls();
                HideWeaponLaser();
                return;
            }
            // Stock shotgun pellets share one physical fire origin. Use the
            // center of the actual two muzzles for both pellets and the guide.
            FireLocation = (FireLocation + SecondMuzzle) * 0.5;
        }
    }
    // A transient socket read can recover on a later component update.
    NativeWeaponReady = 1;
    PlacedMuzzleDistance = VSize(FireLocation - Target);
    PlacedRootError = VSize(M.GetBoneLocation(RootBone) - Target);
    // Presentation follows the socket's actual bore, including a hunting
    // shotgun's opening barrels during reload, independently of stock aim.
    // Keep shot-origin wall safety separate from this literal optical ray.
    LaserMuzzleLocation = FireLocation;
    LaserMuzzleRotation = MuzzleRotation;
    if (!class'VRWeaponAssistSettings'.default.bLaserFromBore && WeaponProfiles[ActiveProfile].LaserSocket != '')
        M.GetSocketWorldLocationAndRotation(WeaponProfiles[ActiveProfile].LaserSocket, LaserMuzzleLocation, LaserMuzzleRotation);
    // The shot leaves along DesiredQ; stock adjusted aim adds back exactly the
    // recoil FireRotation subtracted. A muzzle socket parented to a moving part
    // does not follow that axis: the M79's cooked MuzzleFlash hangs off
    // RW_Barrel, so a gun that breaks open after every single shot would aim
    // its beam down the hinging barrel while the grenade leaves along the
    // receiver. Keep the socket's origin and take the bore the shot uses.
    if (WeaponProfiles[ActiveProfile].bLaserUsesBoreRotation)
        LaserMuzzleRotation = QuatToRotator(QuatProduct(DesiredQ, BoreQ));
    // The hand component's actor follows the torso; targets come from the
    // original grip. The support target follows its animated gun part rather
    // than inheriting reload's untracked arm choreography.
    SetLocation(Human.Location + vect(0,0,1) * Human.BaseEyeHeight);
    SetRotation(BodyRotation);
    // Keep the fill around the held receiver instead of lighting a large
    // head-centered volume. Nearby geometry can receive a little spill;
    // deferred lighting has no per-weapon channel in this shipped renderer.
    HandFillLight.SetTranslation((Hands[WeaponHand].Position + vect(0,0,15) - Location) << Rotation);
    HandFillLight.ForceUpdate(true);
    UpdatePrimarySlide(W, WorldInfo.DeltaSeconds / FMax(WorldInfo.TimeDilation, 0.01));
    for (I = 0; I < 2; ++I)
    {
        // Another presenter or the root neutral rig owns the other hand.
        if (PresentedItem != None && I != WeaponHand && Hands[I].SupportOwner != WeaponHand) continue;
        HandPos = Hands[I].Position;
        HandQ = FreeHandPose.WristRotation(I, I == 0 ? LeftRotation : RightRotation);
        if (I == WeaponHand)
        {
            if (PresentedItem != None && PresentedItem.PrimaryHand < 0)
            {
                GetSupportGripWorld(W, HandPos, HandQ);
                UpdateSupportHandAttachment(W, I);
            }
            else
            {
                // The authored hand whose stock grip this primary holds (the
                // FAMAS shotgun grip takes the stock left hand's, R20).
                RelativeQ = GripRotationInWeapon[PrimaryContactSourceHand()];
                if (I != PrimaryContactSourceHand())
                    RelativeQ = class'VRHandRolePose'.static.RetargetWrist(self,
                        PrimaryContactSourceHand(), I, RelativeQ);
                HandQ = QuatProduct(M.GetBoneQuaternion(RootBone), ReversedGripRotation(RelativeQ));
                HandPos = M.GetBoneLocation(RootBone) + QuatRotateVector(M.GetBoneQuaternion(RootBone), ReversedGripPoint(PrimaryGrip));
                // A turning knife takes the stock twirl's open fingers, frame
                // by frame; rebuild the bound hand when its frame changes.
                FingerFrame = ReverseFingerFrame(W);
                if (AttachedHands[I] != None && AttachedFingerFrame[I] != FingerFrame)
                {
                    AttachedHands[I].DetachFromAny();
                    AttachedHands[I] = None;
                    AttachedHandBones[I] = '';
                }
                UpdateHandAttachment(W, I, RootBone, PrimaryGrip, GripRotationInWeapon[PrimaryContactSourceHand()],
                    false, FingerFrame >= 0 ? KnifeTwirlClip : '', FingerFrame >= 0 ? FingerFrame * ReverseFrameTime : 0.0,
                    PrimaryContactSourceHand());
                ApplyReverseAttachment(W, I);
            }
        }
        else if (Hands[I].SupportOwner == WeaponHand && !IsWeaponReadying(W) && !bReadyPoseSettling)
        {
            // ForceUpdate above has already moved the component: sample its
            // current world support pose only once (pump or hinged barrels).
            GetSupportGripWorld(W, HandPos, HandQ);
            UpdateSupportHandAttachment(W, I);
            HandPos = SlideSupportHand(W, I, HandPos, WorldInfo.DeltaSeconds / FMax(WorldInfo.TimeDilation, 0.01));
            ApplyReverseAttachment(W, I);
            PresentBracedSupport(W, I);
        }
        else UpdateHandAttachment(W, I, '', vect(0,0,0), HandQ);
        if (WristIK[I] != None)
        {
            WristIK[I].BoneTranslation = HandPos;
            WristIK[I].BoneRotation = QuatToRotator(HandQ);
        }
    }
    // A just-detached support hand must evaluate its new controller target
    // before becoming visible; transform updates alone retain its old bones.
    if (bFreeHandPoseNeedsUpdate)
    {
        Arms.ForceSkelUpdate();
        bFreeHandPoseNeedsUpdate = false;
    }
    Arms.ForceUpdate(true);
    // Refresh attachments through their parent, never ForceUpdate a child
    // attached to a bone (that API requires direct actor ownership).
    M.ForceUpdate(true);
    // Wrist equipment samples the bound hand only after this frame's grip
    // creation/attachment refresh. Its bore, particles and shot share that
    // current frame rather than last frame's hand or the hidden neutral rig.
    if (Deadbolt != None && Deadbolt.Update(WeaponHand, FireLocation, FireRotation))
    {
        LaserMuzzleLocation = FireLocation;
        LaserMuzzleRotation = FireRotation;
        // Stock adjusted aim adds the item recoil once; the visible wrist
        // already carries it. Keep the literal laser/art axis unchanged.
        FireRotation -= ItemRecoil;
    }
    if (Ripcord != None && Ripcord.PlaceArt(WeaponHand, FireLocation, FireRotation))
    {
        LaserMuzzleLocation = FireLocation;
        LaserMuzzleRotation = FireRotation;
        FireRotation -= ItemRecoil;
    }
    // A muzzle pushed through a wall cannot start a shot on its far side.
    if (BowInput != None) BowInput.Place(self, FireLocation, FireRotation, LaserMuzzleLocation, LaserMuzzleRotation);
    if (Trace(HitPos, HitNormal, FireLocation, HeadPosition, false) != None)
        FireLocation = HitPos + HitNormal * 2;
    if (AF2011Barrels != None && !AF2011Barrels.Update(self, FireLocation))
    {
        NativeWeaponReady = 0;
        NativeControlsEnabled = 0;
        ReleaseControls();
        HideWeaponLaser();
        return;
    }
    if ((bSightPointAim || bSightLineConvergence) && WeaponProfiles[ActiveProfile].bFirearm && Deadbolt == None && Ripcord == None
        && (W.Class != class'KFWeap_Bow_CompoundBow' || bMeasuredSightLine))
    {
        if (W.Class == class'KFWeap_Bow_CompoundBow')
            // BowInput.Place supplies the current arrow shaft's aim. Drawing
            // changes it independently of the riser's profile bore frame.
            ApplySightAim(W, QuatFromRotator(FireRotation + ItemRecoil), ItemRecoil);
        else ApplySightAim(W, QuatProduct(DesiredQ, BoreQ), ItemRecoil);
    }
    Hands[WeaponHand].FirePosition = FireLocation;
    Hands[WeaponHand].FireRotation = FireRotation;
    if (Ripcord != None) Ripcord.Update(WeaponHand);
    UpdateWeaponLaser(W);
    if (M14Scope != None) M14Scope.Update();
    if (VRTrackedPresentation(W) != None) VRTrackedPresentation(W).UpdateTrackedPresentation(self);
    if (VRWeaponPresenter(self) != None) VRWeaponPresenter(self).MarkCarryVisual();
    if (++PoseCount <= 3 || PoseCount % 300 == 0)
        `log("KF2VR_HANDS placed count=" $ PoseCount @ "weapon=" $ W.Class @ "aim=" $ FireRotation
            @ "root=" $ Target @ "hand=" $ Hands[WeaponHand].Position @ "support=" $ Hands[SupportHand].SupportOwner
            @ "rootError=" $ PlacedRootError @ "muzzleDistance=" $ PlacedMuzzleDistance @ "fire=" $ FireLocation);
}

// Independent wrist equipment keeps the existing exact-item ownership and
// shot-origin publication, while the root's calibrated free-hand rig owns the
// fingers. There is no hidden firearm skeleton or fabricated grip calibration.
simulated function PlaceWristEquipment(KFWeapon W,rotator ItemRecoil)
{
    local vector HitPoint,HitNormal;
    local float Now,Elapsed,Weight,Impulse;
    local int ShotCount;
    NativeWeaponReady=0;
    if (!bCalibrated || W!=ActiveWeapon || (Deadbolt==None && Ripcord==None)
        || W.MySkelMesh==None || FreeHandPose==None
        || WeaponHand<0 || WeaponHand>1 || (NativeValidMask & (1 << WeaponHand))==0)
    { HideWeaponLaser(); return; }
    ClearHandAttachments();
    EnforceWeaponMotion(W);
    UpdateWorldRendering(W);
    UseWorldRendering(W.MySkelMesh);
    // Keep the established recoil impulse/recovery without moving the actual
    // tracked hand or head. Only the forearm tool recoils along its own bore.
    Now=WorldInfo.RealTimeSeconds;
    ShotCount=PresentedItem!=None ? int(PresentedItem.NativeFlashCount) : int(Human.FlashCount);
    if (ShotCount!=LastKickShotCount)
    {
        if (LastKickShotCount>=0 && ShotCount!=0)
        {
            Weight=Loge(FClamp(float(W.minRecoilPitch+W.maxRecoilPitch)*0.5,50,1200)/50)/Loge(24);
            Impulse=0.8+3.2*Weight;
            RecoilKickFrom=RecoilKick;
            RecoilKickPeak=FMin(RecoilKick+Impulse,5);
            RecoilKickStart=Now;
            RecoilKickRecover=0.15+0.45*Weight;
        }
        LastKickShotCount=ShotCount;
    }
    Elapsed=FMax(Now-RecoilKickStart,0);
    if (Elapsed<0.045) RecoilKick=Lerp(RecoilKickFrom,RecoilKickPeak,Elapsed/0.045);
    else RecoilKick=RecoilKickPeak*Exp(-(Elapsed-0.045)*2.3/FMax(RecoilKickRecover,0.05));
    if (RecoilKick<0.02) { RecoilKick=0; RecoilKickPeak=0; }
    if (Deadbolt!=None)
    {
        if (!Deadbolt.Update(WeaponHand,FireLocation,FireRotation)) { HideWeaponLaser(); return; }
    }
    else if (!Ripcord.PlaceArt(WeaponHand,FireLocation,FireRotation)) { HideWeaponLaser(); return; }
    LaserMuzzleLocation=FireLocation;
    LaserMuzzleRotation=FireRotation;
    FireRotation-=ItemRecoil;
    if (Trace(HitPoint,HitNormal,FireLocation,HeadPosition,false)!=None) FireLocation=HitPoint+HitNormal*2;
    Hands[WeaponHand].FirePosition=FireLocation;
    Hands[WeaponHand].FireRotation=FireRotation;
    NativeWeaponReady=1;
    bReadyPoseSettling=IsWeaponReadying(W);
    if (Ripcord!=None) Ripcord.Update(WeaponHand);
    UpdateWeaponLaser(W);
}

simulated function UseWorldRendering(PrimitiveComponent C)
{
    local KFSkeletalMeshComponent Skel;
    local KFParticleSystemComponent Particle;

    if (C == None) return;
    if (C.DepthPriorityGroup != SDPG_World) C.SetDepthPriorityGroup(SDPG_World);
    if (C.bUseViewOwnerDepthPriorityGroup) C.SetViewOwnerDepthPriorityGroup(false, SDPG_World);
    Skel = KFSkeletalMeshComponent(C);
    if (Skel != None && Skel.FOV != 0) Skel.SetFOV(0);
    Particle = KFParticleSystemComponent(C);
    if (Particle != None)
    {
        if (Particle.FOV != 0) Particle.SetFOV(0);
        // Stock shell ejection can explicitly disable depth testing.
        Particle.bDepthTestEnabled = true;
    }
}

simulated function UpdateWorldRendering(KFWeapon W)
{
    local PrimitiveComponent C;
    local int I;
    local LightingChannelContainer Channels;

    NativeKeepWorldDepth = int(NativeDepthSupported != 0);
    // MeshComponent defaults to an occluder. KF2 draws foreground occluders
    // into the world prepass before issuing world visibility queries; the two
    // stereo eyes currently share those query histories. A near-face tracked
    // gun must not cull whole world primitives behind its other-eye silhouette.
    // This only removes its depth-only prepass: the visible forward draw still
    // tests and writes geometric depth, including preserved world/hand depth.
    if (W.MySkelMesh.bUseAsOccluder)
    {
        W.MySkelMesh.bUseAsOccluder = false;
        W.MySkelMesh.ForceUpdate(false);
    }
    foreach W.AllOwnedComponents(class'PrimitiveComponent', C)
        if (C != W.MySkelMesh) UseWorldRendering(C);
    if (NativeDepthSupported != 0)
    {
        if (W.MySkelMesh.DepthPriorityGroup != SDPG_Foreground) W.MySkelMesh.SetDepthPriorityGroup(SDPG_Foreground);
        if (W.MySkelMesh.bUseViewOwnerDepthPriorityGroup) W.MySkelMesh.SetViewOwnerDepthPriorityGroup(false, SDPG_Foreground);
    }
    else UseWorldRendering(W.MySkelMesh);
    UseWorldRendering(Arms);
    // Stock foreground weapons inherit the old arms' shadow parent. Their
    // independent world transforms need their own lighting and bounds.
    if (W.MySkelMesh.ShadowParent != None) W.MySkelMesh.SetShadowParent(None);
    if (W.MySkelMesh.bAllowPerObjectShadows || W.MySkelMesh.CastShadow)
    {
        // KF2's foreground per-object shadow path does not supply world-pass
        // illumination for this late-placed mesh. Use normal dynamic lighting.
        W.MySkelMesh.SetPerObjectShadows(false);
        W.MySkelMesh.CastShadow = false;
        W.MySkelMesh.bCastDynamicShadow = false;
        W.MySkelMesh.ForceUpdate(false);
    }
    Channels = Human.PawnLightingChannel;
    Channels.Dynamic = true;
    // DeferredLightingCommon packs only Indoor/Outdoor into the per-pixel
    // light mask. A private Unnamed channel never reaches world-pass pixels.
    if (!W.MySkelMesh.LightingChannels.Dynamic || W.MySkelMesh.LightingChannels.Indoor != Channels.Indoor
        || W.MySkelMesh.LightingChannels.Outdoor != Channels.Outdoor) W.MySkelMesh.SetLightingChannels(Channels);
    if (!Arms.LightingChannels.Dynamic || Arms.LightingChannels.Indoor != Channels.Indoor
        || Arms.LightingChannels.Outdoor != Channels.Outdoor) Arms.SetLightingChannels(Channels);
    for (I = 0; I < 2; ++I)
    {
        if (AttachedHands[I] == None) continue;
        // Each bound grip is a two-hand mesh posed by the gun's own idle, so
        // its unused hand sits on the gun. A reattach can restore that hand;
        // a left-held pistol then shows both hands bracing it.
        if (AttachedHands[I].bAttached && class'VRBoneVisibility'.static.SetVisible(AttachedHands[I], HandBone(1 - I), false))
        {
            if (OtherHandRevealLogged[I] == 0)
            {
                OtherHandRevealLogged[I] = 1;
                `log("KF2VR_HANDS other-hand-rehidden weapon=" $ W.Class @ "hand=" $ I @ "bone=" $ AttachedHandBones[I]);
            }
        }
        UseWorldRendering(AttachedHands[I]);
        AttachedHands[I].SetFOV(0);
        if (!AttachedHands[I].LightingChannels.Dynamic || AttachedHands[I].LightingChannels.Indoor != Channels.Indoor
            || AttachedHands[I].LightingChannels.Outdoor != Channels.Outdoor) AttachedHands[I].SetLightingChannels(Channels);
    }
    // Arms are detached from the gun for independent IK. Stock W.SetFOV no
    // longer updates them, and equipped sleeves can have their own override.
    for (I = 0; I < `MAX_COSMETIC_ATTACHMENTS; ++I)
    {
        UseWorldRendering(Human.FirstPersonAttachments[I]);
        // Cosmetic sleeves are separate meshes and must not leave detached
        // forearms behind. Character-specific floating gloves can be added
        // later using the same wrist rig and per-character mesh/materials.
        if (Human.FirstPersonAttachments[I] != None) Human.FirstPersonAttachments[I].SetHidden(true);
    }
}

simulated function HideWeaponLaser()
{
    if (M14Scope != None) M14Scope.Suspend();
    if (WeaponLaser != None) WeaponLaser.HideLaser();
}

simulated function UpdateWeaponLaser(KFWeapon W)
{
    local rotator CenterAim;

    if (!bWeaponLasers || !bNativeEnabled || !bCalibrated || NativeControlsEnabled == 0
        || Human.Health <= 0 || (PresentedItem == None && W != Human.Weapon)
        || (W.MySkelMesh.HiddenGame && Deadbolt == None && (Ripcord == None || Ripcord.Rig == None))
        || VRTrackedWeapon(W) != None || !UsesFirearmProfile(W) || W.IsInState('Inactive')
        || W.IsInState('WeaponPuttingDown') || W.IsInState('WeaponEquipping')
        || (NativeValidMask & (1 << WeaponHand)) == 0)
    {
        // Optics evaluate their own tracking/menu/pose gates after this call.
        // Disabling the optional guide must not reset scope eye-relief hysteresis.
        if (WeaponLaser != None) WeaponLaser.HideLaser();
        return;
    }
    if (WeaponLaser == None)
    {
        WeaponLaser = Spawn(class'VRWeaponLaser', self);
        if (WeaponLaser == None) return;
        `log("KF2VR_LASER enabled=true beam=" $ WeaponLaser.Beam.StaticMesh
            @ "dot=" $ WeaponLaser.Dot.StaticMesh @ "depth=world range=weapon-capped-20000");
    }
    // A laser is an optical barrel ray. Never request adjusted aim, magnetism,
    // target adhesion, or spread from the weapon/controller firing code.
    CenterAim = LaserMuzzleRotation;
    WeaponLaser.UpdateAim(W, LaserMuzzleLocation, CenterAim);
}

simulated event Destroyed()
{
    if (Training != None) { Training.Finish(false); Training = None; }
    EndMenuRender();
    if (InventoryFocus != None) { InventoryFocus.Shutdown(); InventoryFocus = None; }
    if (HandInventory != None) { HandInventory.Shutdown(); HandInventory = None; }
    if (HeldInventory != None) { HeldInventory.Shutdown(); HeldInventory = None; }
    if (SpatialHUD != None) { SpatialHUD.Destroy(); SpatialHUD = None; }
    ClearHandAttachments();
    RestoreWeaponMotion();
    if (ActiveWeapon != None && ActiveProfile >= 0 && ActiveWeapon.MySkelMesh != None)
        ActiveWeapon.MySkelMesh.bForceUpdateAttachmentsInTick = bOriginalForceAttachmentsInTick;
    RestoreWeaponRendering();
    RestoreFreeHandsOccluder();
    if (GripPoseMesh != None) { GripPoseMesh.DetachFromAny(); GripPoseMesh = None; }
    if (WeaponLaser != None) { WeaponLaser.Destroy(); WeaponLaser = None; }
    Super.Destroyed();
}

simulated function RestoreFreeHandsOccluder()
{
    // Only the root that converted the pawn's arms owns this snapshot. Item
    // presenters share Arms and must not restore it when one weapon is stowed.
    if (OriginalFreeHandsOccluderMesh == None) return;
    OriginalFreeHandsOccluderMesh.SetPhysicsAsset(OriginalFreeHandsBoundsAsset);
    OriginalFreeHandsOccluderMesh.SetHasPhysicsAssetInstance(bOriginalFreeHandsPhysicsInstance);
    OriginalFreeHandsOccluderMesh.bComponentUseFixedSkelBounds = bOriginalFreeHandsFixedBounds;
    OriginalFreeHandsOccluderMesh.bUseBoundsFromParentAnimComponent = bOriginalFreeHandsParentBounds;
    OriginalFreeHandsBoundsAsset = None;
    if (OriginalFreeHandsOccluderMesh.bUseAsOccluder != bOriginalFreeHandsOccluder
        || OriginalFreeHandsOccluderMesh.bPerBoneMotionBlur != bOriginalFreeHandsBoneMotion)
    {
        OriginalFreeHandsOccluderMesh.bUseAsOccluder = bOriginalFreeHandsOccluder;
        OriginalFreeHandsOccluderMesh.bPerBoneMotionBlur = bOriginalFreeHandsBoneMotion;
        if (OriginalFreeHandsOccluderMesh.bAttached && OriginalFreeHandsOccluderMesh.Owner != None)
            OriginalFreeHandsOccluderMesh.ForceUpdate(false);
    }
    OriginalFreeHandsOccluderMesh = None;
}

simulated function UpdateHands()
{
    local int I;
    local bool Grip, Trigger;
    local vector Zone;
    local quat ZoneRotation;
    local vector SlideAxis;
    local float SlideMin, SlideMax;
    local KFWeapon W;
    Hands[0].Position = LeftPosition;
    Hands[1].Position = RightPosition;
    W = KFWeapon(Human.Weapon);
    Hands[0].AimRotation = ControllerAimRotation(LeftRotation, W);
    Hands[1].AimRotation = ControllerAimRotation(RightRotation, W);
    ConfigureWeapon(W);
    NativeControlsEnabled = int(Supported(W) && ActiveProfile >= 0);
    if (NativeMenuInputBlocked != 0)
    {
        NativeControlsEnabled = 0;
        ReleaseControls();
        PlaceWeapon();
        return;
    }
    // Stock positioning and component transforms may have advanced since the
    // previous draw. Place against the current controller before testing the
    // grab zone, then place again below if support ownership changes.
    PlaceWeapon();
    if (bCarrySupportGrip)
    {
        if ((NativeGripMask & 3) != 3 || (NativeGripActiveMask & 3) != 3 || (NativeValidMask & 3) != 3)
            bCarrySupportGrip = false;
        else if (bCalibrated && NativeWeaponReady != 0 && ActiveProfile >= 0
            && WeaponProfiles[ActiveProfile].SupportBone != '')
        {
            Hands[1 - WeaponHand].SupportOwner = WeaponHand;
            bCarrySupportGrip = false;
        }
    }
    for (I = 0; I < 2; ++I)
    {
        Grip = (NativeGripMask & (1 << I)) != 0;
        Trigger = (NativeTriggerMask & (1 << I)) != 0;
        if ((NativeValidMask & (1 << I)) == 0)
        {
            Hands[I].SupportOwner = -1;
            Hands[I].bGripArmed = false;
            Hands[I].bTriggerArmed = false;
            if (Hands[I].Item != None)
            {
                Hands[I].Item.StopFire(0);
                Hands[I].Item.StopFire(1);
                class'VRBurstFireControl'.static.CancelAction(Hands[I].Item);
                class'VRFlamePresentation'.static.CancelAction(Hands[I].Item);
                if (Hands[I].Item.IsA('KFWeap_MeleeBase')) Hands[I].Item.StopFire(5);
            }
            Hands[I].bTrigger = false;
            continue;
        }
        if ((NativeGripActiveMask & (1 << I)) == 0)
        {
            Hands[I].bGripArmed = false;
            Grip = false;
        }
        else if (!Grip) Hands[I].bGripArmed = true;
        if ((NativeTriggerActiveMask & (1 << I)) == 0)
        {
            Hands[I].bTriggerArmed = false;
            Trigger = false;
            class'VRBurstFireControl'.static.CancelAction(Hands[I].Item);
            class'VRFlamePresentation'.static.CancelAction(Hands[I].Item);
        }
        else if (!Trigger && (I == 0 ? LeftTriggerValue : RightTriggerValue) <= 0.1)
            Hands[I].bTriggerArmed = true;
        if (!Grip) Hands[I].SupportOwner = -1;
        if (Grip && !Hands[I].bGrip && Hands[I].bGripArmed && I != WeaponHand && bCalibrated
            && GetSupportGripWorld(W, Zone, ZoneRotation))
        {
            SupportSlide[I] = 0;
            if (VSize(Hands[I].Position - Zone) < 18)
                Hands[I].SupportOwner = WeaponHand;
            else if (SupportSlideRange(W, SlideAxis, SlideMin, SlideMax)
                && class'VRPhysicalMelee'.static.SegmentDistance(Zone + SlideAxis * SlideMin, Zone + SlideAxis * SlideMax,
                    Hands[I].Position) < 18)
            {
                // B&S grabs a handle anywhere along it.
                Hands[I].SupportOwner = WeaponHand;
            }
            // The slide starts where the hand closed.
            if (Hands[I].SupportOwner == WeaponHand && SupportSlideRange(W, SlideAxis, SlideMin, SlideMax))
                SupportSlide[I] = FClamp((Hands[I].Position - Zone) dot SlideAxis, SlideMin, SlideMax);
        }
        Hands[I].bGrip = Grip;
    }
    NativeHudSuppressMask = (Hands[0].SupportOwner >= 0 ? 1 : 0) | (Hands[1].SupportOwner >= 0 ? 2 : 0);
    PlaceWeapon();
    if (!Supported(W) || !bCalibrated || NativeWeaponReady == 0)
    {
        // An item whose mesh cannot calibrate (Source meshes carry no left
        // hand bone) must not strand the player: Y still selects the next item.
        if ((NativeButtonMask & NativeButtonActiveMask & 2) != 0 && (PreviousButtons & 2) == 0) SelectNextItem();
        PreviousButtons = (PreviousButtons & ~2) | (NativeButtonMask & NativeButtonActiveMask & 2);
        return;
    }
    if ((NativeValidMask & (1 << WeaponHand)) == 0)
    {
        ReleaseControls();
        return;
    }
    NativeButtonMask = FilterWeaponButtons(NativeButtonMask, NativeButtonActiveMask);
    if (VRTrackedWeapon(W) != None)
    {
        VRTrackedWeapon(W).UpdateTrackedInput(self);
        return;
    }
    if (W.IsA('KFWeap_MeleeBase'))
    {
        class'VRMeleeControls'.static.Update(self, W);
        return;
    }
    I = WeaponHand;
    Trigger = (NativeTriggerMask & (1 << I)) != 0 && Hands[I].bTriggerArmed && (NativeValidMask & (1 << I)) != 0;
    if (Trigger != Hands[I].bTrigger)
    {
        if (Trigger)
        {
            class'VRFlamePresentation'.static.Wake(self, W);
            if (W.IsA('KFWeap_Healer_Syringe') && VSize(Hands[I].Position - (HeadPosition - vect(0,0,35))) < 32)
                W.StartFire(1);
            else if (WeaponProfiles[ActiveProfile].bGripAltFire && Hands[I].bGrip && Hands[I].bGripArmed)
                W.StartFire(1);
            else W.StartFire(0);
        }
        else { W.StopFire(0); W.StopFire(1); }
        Hands[I].bTrigger = Trigger;
    }
    // Both lower face buttons reload the currently equipped prototype gun.
    // Keep their physical bits separate for per-hand ownership as inventory
    // support expands. Left trigger uses the stock interact path exclusively.
    if ((NativeButtonMask & 9) != 0 && (PreviousButtons & 9) == 0)
    {
        W.StartFire(2);
    }
    if ((NativeButtonMask & 9) == 0 && (PreviousButtons & 9) != 0) W.StopFire(2);
    if ((NativeButtonMask & 2) != 0 && (PreviousButtons & 2) == 0) SelectNextItem();
    if ((NativeButtonMask & 4) != 0 && (PreviousButtons & 4) == 0) Human.ToggleEquipment();
    PreviousButtons = NativeButtonMask;
}

// Native calls this when a local melee item plays its stock block or parry
// effects (damage and grabs, solo or as a network client). The stock sound and
// particle remain; this adds the one cue a VR player reliably notices.
// Highlight log (-PromoEvents). The native adapter records each call in the
// session's promo-events.jsonl with its own clock; the body does nothing.
// Callers only call it while NativePromoEvents is set (-PromoEvents on). Subject is the
// weapon or Zed involved, Value an action-specific number (rounds added,
// release speed in UU/s). tools/multiplayer/promo_shots.py reads them.
simulated final function NativePromoAction(byte Action, Object Subject, int Value) {}

// Melee spec G9: the authority reports a blocked or parried hit. The stock
// sound and particle for this weapon and damage type play where the hit met
// the guard, the weapon is shoved, the perk hears of it and the hands pulse.
simulated function PlayGuardEffect(KFWeapon W, byte BlockType, bool bParried, vector From, int Damage)
{
    local VRHandsBridge Root;
    local VRWeaponRuntime R;
    local VRPhysicalMelee M;
    local KFWeap_MeleeBase Melee;
    local KFWeap_SMG_G18 Shield;
    local AkBaseSoundObject Sound;
    local ParticleSystem Template;
    local KFPerk Perk;
    Root = RootBridge != None ? RootBridge : self;
    if (W == None || W.bDeleteMe) return;
    Melee = KFWeap_MeleeBase(W);
    Shield = KFWeap_SMG_G18(W);
    if (Melee != None)
    {
        if (bParried) Melee.GetParryEffects(BlockType, Sound, Template);
        else Melee.GetBlockEffects(BlockType, Sound, Template);
        if (Root.HeldInventory != None) R = Root.HeldInventory.FindItem(W);
        if (R != None && R.Presenter != None) M = R.Presenter.PhysicalMelee;
        else if (W == Root.ActiveWeapon) M = Root.PhysicalMelee;
        if (M != None && M.Weapon == W) M.GuardImpact(From, bParried, Damage, Sound, Template);
        else Melee.PlayLocalBlockEffects(Sound, Template);
    }
    else if (Shield != None)
    {
        Shield.GetBlockEffects(BlockType, Sound, Template);
        Shield.PlayLocalBlockEffects(Sound, Template);
    }
    else return;
    Perk = Root.PC != None ? Root.PC.GetPerk() : None;
    if (Perk != None)
    {
        if (bParried) Perk.SetSuccessfullParry();
        else Perk.SetSuccessfullBlock();
    }
    Root.NotifyMeleeDefense(W, bParried ? 1 : 0);
}

simulated function NotifyMeleeDefense(KFWeapon W, int Parried)
{
    local VRWeaponRuntime R;
    local int Hand, Mask;
    Hand = -1;
    if (W == None) return;
    if (HeldInventory != None) R = HeldInventory.FindItem(W);
    if (R != None) Hand = R.PrimaryHand;
    else if (W == ActiveWeapon) Hand = WeaponHand;
    if (Hand < 0 || Hand > 1) return;
    Mask = 1 << Hand;
    if (Hands[1 - Hand].SupportOwner == Hand) Mask = 3;
    class'VRMeleeControls'.static.Pulse(self, Mask, Parried != 0 ? 1.0 : 0.65, Parried != 0 ? 0.12 : 0.05);
    if (Parried != 0 && NativePromoEvents != 0) NativePromoAction(PROMO_PARRY, W, Hand);
    `log("KF2VR_MELEE_DEFENSE kind=" $ (Parried != 0 ? "parry" : "block") @ "weapon=" $ W.Class @ "hand=" $ Hand);
}

simulated function ReleaseControls()
{
    local int I;
    if (InventoryFocus != None) InventoryFocus.Shutdown();
    if (PhysicalMelee != None) PhysicalMelee.Cancel();
    if (PhysicalBash != None) PhysicalBash.Cancel();
    if (RootBridge == None && HandInventory != None) HandInventory.CancelInput();
    if (VRTrackedWeapon(ActiveWeapon) != None) VRTrackedWeapon(ActiveWeapon).CancelTrackedInput();
    bCarrySupportGrip = false;
    ArmedButtons = 0;
    LatchedXAction = 0;
    for (I = 0; I < 2; ++I)
    {
        Hands[I].SupportOwner = -1;
        Hands[I].bGripArmed = false;
        Hands[I].bTriggerArmed = false;
        Hands[I].bGrip = false;
        Hands[I].bTrigger = false;
        if (Hands[I].Item != None)
        {
            Hands[I].Item.StopFire(0);
            Hands[I].Item.StopFire(1);
            Hands[I].Item.StopFire(2);
            class'VRBurstFireControl'.static.CancelAction(Hands[I].Item);
            class'VRFlamePresentation'.static.CancelAction(Hands[I].Item);
            if (Hands[I].Item.IsA('KFWeap_MeleeBase')) Hands[I].Item.StopFire(5);
            Hands[I].Item.SetIronSights(false);
        }
    }
    PreviousButtons = NativeButtonMask;
}

simulated function SelectNextItem()
{
    local Inventory Item;
    local int Offset, NextProfile, CurrentProfile;
    if (Human == None || Human.InvManager == None || WeaponProfiles.Length == 0) return;
    // A held item still awaiting content has no ActiveWeapon; continue from it
    // rather than restarting the profile order.
    CurrentProfile = FindWeaponProfile(ActiveWeapon != None ? ActiveWeapon : KFWeapon(Human.Weapon));
    // Skip missing/sold items and wrap the shared profile order.
    for (Offset = 1; Offset <= WeaponProfiles.Length; ++Offset)
    {
        NextProfile = (CurrentProfile + Offset) % WeaponProfiles.Length;
        // The same exact-class boundary as ownership: cycling must not stop on
        // an unaudited subclass that merely inherits this profile's name.
        for (Item = Human.InvManager.InventoryChain; Item != None; Item = Item.Inventory)
            if (KFWeapon(Item) != None && FindWeaponProfile(KFWeapon(Item)) == NextProfile)
            {
                Human.InvManager.SetCurrentWeapon(Weapon(Item));
                return;
            }
    }
}

defaultproperties
{
    RiotShieldGuardHalf=12743
    // Stock knife twirl, Guncheck_v3 at 29.22 fps (tools/re/melee_flip_candidates.py):
    // frames 33-39 turning in, 39-46 turning back, degrees from Idle.
    ReverseFrameTime=0.0342
    ReverseInDegrees(0)=0
    ReverseInDegrees(1)=14.2
    ReverseInDegrees(2)=40.7
    ReverseInDegrees(3)=76.3
    ReverseInDegrees(4)=107.8
    ReverseInDegrees(5)=139.3
    ReverseInDegrees(6)=180
    ReverseOutDegrees(0)=180
    ReverseOutDegrees(1)=222.5
    ReverseOutDegrees(2)=263
    ReverseOutDegrees(3)=296.4
    ReverseOutDegrees(4)=322.7
    ReverseOutDegrees(5)=338.9
    ReverseOutDegrees(6)=349
    ReverseOutDegrees(7)=360
    KnifeReverseAxis=(X=0.08,Y=1,Z=-0.02)
    KnifeReversePivot=(X=-0.3,Y=0,Z=2.0)
    KatanaReverseAxis=(X=0,Y=-1,Z=0)
    // Stock Katana wipe (Clean_NoBlood at 31.2 fps, frames 0-10, 0 to 91
    // degrees) stretched to 180; it turns back the way it came.
    KatanaFrameTime=0.0321
    KatanaInDegrees(0)=0
    KatanaInDegrees(1)=13.8
    KatanaInDegrees(2)=29.7
    KatanaInDegrees(3)=53.4
    KatanaInDegrees(4)=73.2
    KatanaInDegrees(5)=94.9
    KatanaInDegrees(6)=120.7
    KatanaInDegrees(7)=152.3
    KatanaInDegrees(8)=168.1
    KatanaInDegrees(9)=178
    KatanaInDegrees(10)=180
    KatanaOutDegrees(0)=180
    KatanaOutDegrees(1)=178
    KatanaOutDegrees(2)=168.1
    KatanaOutDegrees(3)=152.3
    KatanaOutDegrees(4)=120.7
    KatanaOutDegrees(5)=94.9
    KatanaOutDegrees(6)=73.2
    KatanaOutDegrees(7)=53.4
    KatanaOutDegrees(8)=29.7
    KatanaOutDegrees(9)=13.8
    KatanaOutDegrees(10)=0
    KnifeTwirlClip=Guncheck_v3
    AttachedFingerFrame(0)=-1
    AttachedFingerFrame(1)=-1
    // A shared pouch in front of the belly, from the body pivot 15 below the
    // eyes: about where the old hip pouches meet in the middle.
    SharedPouchDefault=(X=22,Y=0,Z=-45)
    SharedPouchSpread=4.0
    // Real-size magazines read small at the belt and are easy to miss.
    DefaultPouchMagazineSize=150
    // Hover rings: long guns red, sidearms red and a little larger, syringe
    // turquoise and smaller, knife red (palette in VRBodySlots).
    DefaultRingColor(0)=0
    DefaultRingColor(1)=0
    DefaultRingColor(2)=1
    DefaultRingColor(3)=0
    DefaultRingBrightness(0)=70
    DefaultRingBrightness(1)=70
    DefaultRingBrightness(2)=70
    DefaultRingBrightness(3)=70
    DefaultRingSize(0)=100
    DefaultRingSize(1)=120
    DefaultRingSize(2)=80
    DefaultRingSize(3)=100
    // The grenade: orange. The knife ring starts off: it sits in plain reach.
    DefaultRingColor(4)=5
    DefaultRingBrightness(4)=70
    DefaultRingSize(4)=100
    DefaultRingOn(0)=1
    DefaultRingOn(1)=1
    DefaultRingOn(2)=1
    DefaultRingOn(3)=0
    DefaultRingOn(4)=1
    bExperimentalInteractions=false
    bExperimentalFeatures=false
    bLivingArmLoss=false
    bSupportHandCarry=true
    bRealisticAmmo=false
    bKeepChamberedRound=false
    bLoseReloadAmmo=false
    bRecoverMagazineAmmo=false
    ReloadPreset=0
    bWorldWeaponDrops=true
    WorldDropReturnPolicy=0
    WorldDropReturnSeconds=5.0
    bWorldDropRadialRecall=false
    BraceFaceClearance=50
    BraceMaxCorrection=30
    BraceSmoothTime=0.06
    NativeLeanAllowance=0.05
    ZedLeanMetres=0.40
    ZedContactGap=25.0
    LeanWallMargin=12.0
    BodyNeckLength=15.0
    // Config defaults are seeded through tools/vr-defaults.json; the SDK
    // ignores config assignments here.
    // Local diffuse fill restores readable first-person albedo in the world
    // pass. KF2 deferred shading supports only Indoor/Outdoor channel bits;
    // using an Unnamed channel silently excluded the old fill from every pixel.
    // A soft NdotL term lights rough surfaces without adding specular glare.
    Begin Object Class=PointLightComponent Name=VRHandFill
        Brightness=0.12
        LightColor=(R=255,G=244,B=232,A=255)
        Radius=120
        FalloffExponent=2
        Hardness=0.25
        bDisableSpecular=true
        CastShadows=false
        CastStaticShadows=false
        CastDynamicShadows=false
        bEnabled=false
        bForceDynamicLight=true
        bCanAffectDynamicPrimitivesOutsideDynamicChannel=true
        bOverrideAutoLightingChannels=true
        LightingChannels=(Indoor=true,Outdoor=true,Dynamic=true,bInitialized=true)
    End Object
    HandFillLight=VRHandFill
    Components.Add(VRHandFill)
    RemoteRole=ROLE_None
    bHidden=false
    WeaponHand=1
    ActiveProfile=-1
    NativeHandlingEnabled=1
    WeaponProfiles(0)=(WeaponClassName=KFWeap_Shotgun_MB500,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Pump,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(1)=(WeaponClassName=KFWeap_Pistol_9mm,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true)
    WeaponProfiles(2)=(WeaponClassName=KFWeap_Healer_Syringe,RootBone=RW_Weapon,IdleAnimation=Idle,AlternateKind=2)
    WeaponProfiles(3)=(WeaponClassName=KFWeap_Shotgun_DoubleBarrel,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Barrel,MuzzleSocket=MuzzleFlashLeft,SecondaryMuzzleSocket=MuzzleFlashRight,bFirearm=true,bGripAltFire=true,AlternateKind=2)
    WeaponProfiles(4)=(WeaponClassName=KFWeap_Shotgun_AA12,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bGripAltFire=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(5)=(WeaponClassName=KFWeap_Shotgun_M4,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(6)=(WeaponClassName=KFWeap_AssaultRifle_AR15,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ForeGrip,MuzzleSocket=MuzzleFlash,bFirearm=true,bGripAltFire=true,AlternateKind=1,PrimaryModeLabel="BURST",AlternateModeLabel="SEMI")
    // HX25 Idle authors a wrap grip only 6.31 units between wrists. Keep the
    // primary wrist's aim and calibrate support from its own pose on the receiver.
    WeaponProfiles(7)=(WeaponClassName=KFWeap_GrenadeLauncher_HX25,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true)
    WeaponProfiles(8)=(WeaponClassName=KFWeap_Pistol_Medic,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true,bGripAltFire=true,AlternateKind=2)
    WeaponProfiles(9)=(WeaponClassName=KFWeap_Flame_CaulkBurn,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(10)=(WeaponClassName=KFWeap_Rifle_Winchester1894,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(11)=(WeaponClassName=KFWeap_SMG_MP7,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ForeGrip,MuzzleSocket=MuzzleFlash,bFirearm=true,bGripAltFire=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(12)=(WeaponClassName=KFWeap_Blunt_Crovel,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bPhysicalMelee=true,MeleeHeadStart=(X=1.1,Y=0.2,Z=20.3),MeleeHeadEnd=(X=-1.1,Y=-0.4,Z=45.9),MeleeRadius=8.2)
    WeaponProfiles(13)=(WeaponClassName=KFWeap_Revolver_Rem1858,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true,bUseSharedPistolBrace=true)
    WeaponProfiles(14)=(WeaponClassName=KFWeap_Pistol_Deagle,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true)
    WeaponProfiles(15)=(WeaponClassName=KFWeap_GrenadeLauncher_M79,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Barrel,MuzzleSocket=MuzzleFlash,bFirearm=true,bLaserUsesBoreRotation=true)
    WeaponProfiles(16)=(WeaponClassName=KFWeap_RocketLauncher_RPG7,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(17)=(WeaponClassName=KFWeap_Shotgun_DragonsBreath,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Pump,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(18)=(WeaponClassName=KFWeap_AssaultRifle_SCAR,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ForeGrip,MuzzleSocket=MuzzleFlash,bFirearm=true,bGripAltFire=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(19)=(WeaponClassName=KFWeap_AssaultRifle_AK12,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ForeGrip,MuzzleSocket=MuzzleFlash,bFirearm=true,bGripAltFire=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="BURST")
    WeaponProfiles(20)=(WeaponClassName=KFWeap_Revolver_SW500,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true)
    WeaponProfiles(21)=(WeaponClassName=KFWeap_Flame_Flamethrower,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(22)=(WeaponClassName=KFWeap_Rifle_M14EBR,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,LaserSocket=LaserSight,bFirearm=true)
    WeaponProfiles(23)=(WeaponClassName=KFWeap_Pistol_AF2011,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true)
    WeaponProfiles(24)=(WeaponClassName=KFWeap_Blunt_Pulverizer,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_PumpActionHandle,MuzzleSocket=MuzzleFlash,bPhysicalMelee=true,MeleeHeadStart=(X=-20.6,Y=-0.2,Z=38.8),MeleeHeadEnd=(X=11.5,Y=-0.4,Z=39.1),MeleeRadius=4.6)
    WeaponProfiles(25)=(WeaponClassName=KFWeap_Pistol_Flare,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true,bUseSharedPistolBrace=true)
    WeaponProfiles(26)=(WeaponClassName=KFWeap_Pistol_HRGWinterbite,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true,bUseSharedPistolBrace=true)
    WeaponProfiles(27)=(WeaponClassName=KFWeap_Pistol_G18C,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(28)=(WeaponClassName=KFWeap_Pistol_ChiappaRhino,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true)
    WeaponProfiles(29)=(WeaponClassName=KFWeap_HRG_93R,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true)
    WeaponProfiles(30)=(WeaponClassName=KFWeap_Pistol_Colt1911,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true)
    WeaponProfiles(31)=(WeaponClassName=KFWeap_HRG_Revolver_Buckshot,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true)
    // Bladed Pistol: swinging the fixed forward blade delivers its stock slash
    // (BASH_FIREMODE); the trigger keeps firing sawblades. Capsule from
    // tools/re/measure_melee_head.py bladedpistol.
    WeaponProfiles(32)=(WeaponClassName=KFWeap_Pistol_Bladed,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true,bPhysicalMelee=true,MeleeHeadStart=(X=26.4,Y=0.5,Z=6.3),MeleeHeadEnd=(X=49,Y=-0.7,Z=6.6),MeleeRadius=5.1)
    WeaponProfiles(33)=(WeaponClassName=KFWeap_Pistol_Blunderbuss,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true,AlternateKind=2,bForegripSupport=true)
    WeaponProfiles(34)=(WeaponClassName=KFWeap_Pistol_HRGScorcher,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true,AlternateKind=2)
    WeaponProfiles(35)=(WeaponClassName=KFWeap_Shotgun_HRG_Kaboomstick,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Barrel,MuzzleSocket=MuzzleFlashLeft,SecondaryMuzzleSocket=MuzzleFlashRight,bFirearm=true,AlternateKind=2)
    WeaponProfiles(36)=(WeaponClassName=KFWeap_AssaultRifle_FNFal,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(37)=(WeaponClassName=KFWeap_AssaultRifle_Medic,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(38)=(WeaponClassName=KFWeap_AssaultRifle_Bullpup,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Shroud,MuzzleSocket=MuzzleFlash,bFirearm=true,bGripAltFire=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(39)=(WeaponClassName=KFWeap_SMG_P90,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bGripAltFire=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(40)=(WeaponClassName=KFWeap_SMG_Kriss,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ForeGrip,MuzzleSocket=MuzzleFlash,bFirearm=true,bGripAltFire=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(41)=(WeaponClassName=KFWeap_HRG_Energy,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true,AlternateKind=1,PrimaryModeLabel="SEMI",AlternateModeLabel="CHARGED")
    WeaponProfiles(43)=(WeaponClassName=KFWeap_Shotgun_HZ12,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ForeGrip,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(44)=(WeaponClassName=KFWeap_Shotgun_ElephantGun,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlashLeft,bFirearm=true,SecondaryMuzzleSocket=MuzzleFlashRight,AlternateKind=2)
    WeaponProfiles(45)=(WeaponClassName=KFWeap_Shotgun_S12,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(46)=(WeaponClassName=KFWeap_Shotgun_Nailgun,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="SPREAD",AlternateModeLabel="SINGLE")
    WeaponProfiles(49)=(WeaponClassName=KFWeap_HRG_BallisticBouncer,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(50)=(WeaponClassName=KFWeap_AssaultRifle_MKB42,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(55)=(WeaponClassName=KFWeap_SMG_Mac10,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(51)=(WeaponClassName=KFWeap_AssaultRifle_FAMAS,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(52)=(WeaponClassName=KFWeap_Minigun,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bPhysicalLowerHandlePrimary=true)
    WeaponProfiles(53)=(WeaponClassName=KFWeap_LMG_Stoner63A,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ForeGrip,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(54)=(WeaponClassName=KFWeap_LMG_MG3,RootBone=RW_Weapon,BoreRotation=(Pitch=16384,Yaw=32768,Roll=16384),IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SPREAD")
    WeaponProfiles(56)=(WeaponClassName=KFWeap_HuskCannon,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(57)=(WeaponClassName=KFWeap_Beam_Microwave,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(58)=(WeaponClassName=KFWeap_AssaultRifle_Microwave,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="BURST")
    WeaponProfiles(59)=(WeaponClassName=KFWeap_HRG_Dragonbreath,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash01,bFirearm=true,SecondaryMuzzleSocket=MuzzleFlash03,AlternateKind=2)
    // Door-only tool, drawn from the door prompt (VRDoorWelding); not on the wheel.
    // Audited like a gun (build/welder-audit): a one-handed pistol grip whose
    // right hand holds RW_Weapon within 0.4 UU / 1.6 deg through Idle, Idle_Weld
    // and ShootLoop, with the left hand off the tool. bFirearm gives it the
    // controller aim correction and the pointing beam. MuzzleFlash rides
    // RW_Welder_Base, which slides 3.5 UU during welding, so the beam takes the
    // shot's aim rather than that socket's rotation.
    WeaponProfiles(60)=(WeaponClassName=KFWeap_Welder,RootBone=RW_Weapon,IdleAnimation=Idle,MuzzleSocket=MuzzleFlash,bLaserUsesBoreRotation=true,bFirearm=true,bOneHanded=true,AlternateKind=3)
    WeaponProfiles(61)=(WeaponClassName=KFWeap_RocketLauncher_ThermiteBore,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Handle,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(62)=(WeaponClassName=KFWeap_AssaultRifle_HRGIncendiaryRifle,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(63)=(WeaponClassName=KFWeap_RocketLauncher_Seeker6,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="SINGLE",AlternateModeLabel="LOCK-ON")
    WeaponProfiles(64)=(WeaponClassName=KFWeap_RocketLauncher_SealSqueal,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(65)=(WeaponClassName=KFWeap_HRG_Crossboom,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(66)=(WeaponClassName=KFWeap_HRG_Boomy,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ForeGrip,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(67)=(WeaponClassName=KFWeap_GrenadeLauncher_M32,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(68)=(WeaponClassName=KFWeap_ZedMKIII,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(69)=(WeaponClassName=KFWeap_GravityImploder,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(70)=(WeaponClassName=KFWeap_AssaultRifle_M16M203,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(71)=(WeaponClassName=KFWeap_SMG_MP5RAS,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ForeGrip,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="BURST")
    WeaponProfiles(72)=(WeaponClassName=KFWeap_SMG_HK_UMP,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ForeGripAngle,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="BURST")
    WeaponProfiles(73)=(WeaponClassName=KFWeap_AssaultRifle_Thompson,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ForeGrip,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(74)=(WeaponClassName=KFWeap_AssaultRifle_G36C,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(75)=(WeaponClassName=KFWeap_HRG_Nailgun,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="SPREAD",AlternateModeLabel="SINGLE")
    WeaponProfiles(76)=(WeaponClassName=KFWeap_HRG_Stunner,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(77)=(WeaponClassName=KFWeap_HRG_BarrierRifle,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ForeGrip,MuzzleSocket=MuzzleFlash,bFirearm=true,bPrimaryWristAim=true,AlternateKind=1)
    // Riot Shield: one-handed Glock; the empty off hand raises the shield (UpdateRiotShield).
    WeaponProfiles(78)=(WeaponClassName=KFWeap_SMG_G18,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=LW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(79)=(WeaponClassName=KFWeap_Rifle_CenterfireMB464,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    // Sharpshooter scopes: the M99, Rail Gun and Head Hunter use the physical
    // optic (VRM14Scope). Rail Gun AUTO counts as sighted so it locks (IsSeekerLockOn).
    WeaponProfiles(80)=(WeaponClassName=KFWeap_Rifle_M99,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(81)=(WeaponClassName=KFWeap_Rifle_RailGun,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="MANUAL")
    // Mosin: stock melee-base rifle; X/A holds the stock block, X/A + trigger the bayonet bash.
    WeaponProfiles(82)=(WeaponClassName=KFWeap_Rifle_MosinNagant,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bPhysicalMelee=true,MeleeHeadStart=(X=85.2,Y=0.2,Z=5.9),MeleeHeadEnd=(X=152.1,Y=-1.5,Z=8.1),MeleeRadius=3)
    WeaponProfiles(83)=(WeaponClassName=KFWeap_HRG_CranialPopper,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Housing,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    // Crossbow and Corrupter Carbine use the physical optic (VRM14Scope).
    WeaponProfiles(84)=(WeaponClassName=KFWeap_Bow_Crossbow,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    // Compound Bow: manual arrow nock and free-hand string draw own firing.
    // RW_Weapon is the arrow; the left wrist holds the riser. In that root
    // frame the arrow points +Z and the top limb is +X. Preserve both axes.
    WeaponProfiles(85)=(WeaponClassName=KFWeap_Bow_CompoundBow,RootBone=LW_Weapon,BoreRotation=(Pitch=16384,Roll=32768),IdleAnimation=Idle,SupportBone=RW_Sight,MuzzleSocket=MuzzleFlash,bFirearm=true,bLeftHandPrimary=true,bLaserUsesBoreRotation=true,AlternateKind=1,PrimaryModeLabel="SHARP",AlternateModeLabel="CRYO")
    // HRG Beluga Beat: the off hand rides the charging handle it works each shot.
    WeaponProfiles(86)=(WeaponClassName=KFWeap_HRG_SonicGun,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ChargingHandle,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(87)=(WeaponClassName=KFWeap_Rifle_ParasiteImplanter,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(88)=(WeaponClassName=KFWeap_SMG_Medic,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(89)=(WeaponClassName=KFWeap_Shotgun_Medic,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(90)=(WeaponClassName=KFWeap_AssaultRifle_MedicRifleGrenadeLauncher,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(91)=(WeaponClassName=KFWeap_Rifle_Hemogoblin,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Housing,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    // HRG Incision subclasses the Rail Gun: its targeting locks only while sighted, in both modes,
    // so IsSeekerLockOn keeps it sighted (bUseAltFireMode stays false; X/A + trigger fires the dart).
    WeaponProfiles(92)=(WeaponClassName=KFWeap_Rifle_HRGIncision,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(93)=(WeaponClassName=KFWeap_HRG_MedicMissile,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    WeaponProfiles(94)=(WeaponClassName=KFWeap_HRG_Healthrower,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ActuatorHandle,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(95)=(WeaponClassName=KFWeap_HRG_Vampire,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(96)=(WeaponClassName=KFWeap_Mine_Reconstructor,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(97)=(WeaponClassName=KFWeap_Ice_FreezeThrower,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_ActuatorHandle,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(98)=(WeaponClassName=KFWeap_AssaultRifle_LazerCutter,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="CHARGE")
    WeaponProfiles(99)=(WeaponClassName=KFWeap_HRG_EMP_ArcGenerator,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(100)=(WeaponClassName=KFWeap_HRG_Locust,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="SINGLE",AlternateModeLabel="LOCK-ON")
    WeaponProfiles(101)=(WeaponClassName=KFWeap_ShrinkRayGun,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bOneHanded=true,bPistolBrace=true,bUseSharedPistolBrace=true)
    WeaponProfiles(102)=(WeaponClassName=KFWeap_AssaultRifle_HRGTeslauncher,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=2)
    WeaponProfiles(103)=(WeaponClassName=KFWeap_Eviscerator,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bPhysicalMelee=true,MeleeHeadStart=(X=78,Y=0.2,Z=-8.1),MeleeHeadEnd=(X=141.2,Y=0.2,Z=-10.3),MeleeRadius=14)
    // Melee: button-driven stock melee, as the Crovel. Knives and the Bone Crusher
    // (shield on the off arm) are one-handed; all perk knives share the Commando knife anims.
    // Offline Idle measurement: left wrist is 16.6 units lower than the right
    // below the Krampus Axe head. Seat the primary hand at that lower butt grip.
    WeaponProfiles(104)=(WeaponClassName=KFWeap_Edged_AbominationAxe,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bPhysicalMelee=true,bPhysicalLowerHandlePrimary=true,MeleeHeadStart=(X=-30,Y=0.4,Z=51.4),MeleeHeadEnd=(X=33.6,Y=0.3,Z=51.4),MeleeRadius=12)
    WeaponProfiles(105)=(WeaponClassName=KFWeap_Edged_Scythe,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bPhysicalMelee=true,MeleeHeadStart=(X=-43.9,Y=0,Z=36),MeleeHeadEnd=(X=-6.8,Y=0,Z=-40.5),MeleeRadius=8.6)
    // Fire Axe Idle puts the left wrist at Z=-33.3 and right at Z=11.4 while
    // the head is Z=40-42. Its lower left butt grip is the physical primary.
    WeaponProfiles(106)=(WeaponClassName=KFWeap_Edged_FireAxe,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bPhysicalMelee=true,bPhysicalLowerHandlePrimary=true,MeleeHeadStart=(X=-14.2,Y=0,Z=40.7),MeleeHeadEnd=(X=14.5,Y=0,Z=40.7),MeleeRadius=5.1)
    WeaponProfiles(107)=(WeaponClassName=KFWeap_Blunt_MedicBat,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bPhysicalMelee=true,MeleeHeadStart=(X=-1.5,Y=0,Z=25.9),MeleeHeadEnd=(X=-0.5,Y=0,Z=54.1),MeleeRadius=5.4)
    WeaponProfiles(108)=(WeaponClassName=KFWeap_Edged_IonThruster,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bPhysicalMelee=true,MeleeHeadStart=(X=0,Y=0,Z=33.5),MeleeHeadEnd=(X=-0.8,Y=0,Z=123),MeleeRadius=1.5)
    WeaponProfiles(109)=(WeaponClassName=KFWeap_Edged_Katana,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bPhysicalMelee=true,MeleeHeadStart=(X=0,Y=-0.6,Z=10.5),MeleeHeadEnd=(X=0,Y=-15.4,Z=89.5),MeleeRadius=4.5)
    WeaponProfiles(110)=(WeaponClassName=KFWeap_Blunt_ChainBat,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bPhysicalMelee=true,MeleeHeadStart=(X=-0.1,Y=-0.7,Z=48.8),MeleeHeadEnd=(X=0,Y=0.5,Z=81.2),MeleeRadius=5.8)
    WeaponProfiles(111)=(WeaponClassName=KFWeap_Edged_Zweihander,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bPhysicalMelee=true,MeleeHeadStart=(X=-0.2,Y=0,Z=38.5),MeleeHeadEnd=(X=0,Y=0,Z=130.5),MeleeRadius=2.9)
    WeaponProfiles(112)=(WeaponClassName=KFWeap_Blunt_PowerGloves,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,bPhysicalMelee=true,bPhysicalDualGauntlets=true,MeleeHeadStart=(X=25,Y=-8.3,Z=3.4),MeleeHeadEnd=(X=25,Y=8.3,Z=3.4),MeleeRadius=5.7)
    WeaponProfiles(113)=(WeaponClassName=KFWeap_Blunt_MaceAndShield,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,bPhysicalMelee=true,MeleeHeadStart=(X=0,Y=-0.3,Z=63.3),MeleeHeadEnd=(X=0,Y=0.3,Z=82),MeleeRadius=7)
    WeaponProfiles(114)=(WeaponClassName=KFWeap_Knife_Commando,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,bPhysicalMelee=true,MeleeHeadStart=(X=-0.2,Y=0,Z=7.5),MeleeHeadEnd=(X=0.1,Y=0,Z=27.1),MeleeRadius=2.5)
    WeaponProfiles(115)=(WeaponClassName=KFWeap_Knife_Gunslinger,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,bPhysicalMelee=true,MeleeHeadStart=(X=-0.3,Y=0,Z=6),MeleeHeadEnd=(X=-0.7,Y=0,Z=30.5),MeleeRadius=3.6)
    WeaponProfiles(116)=(WeaponClassName=KFWeap_Knife_Firebug,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,bPhysicalMelee=true,MeleeHeadStart=(X=0.7,Y=0,Z=8),MeleeHeadEnd=(X=6.4,Y=0,Z=17),MeleeRadius=3)
    WeaponProfiles(117)=(WeaponClassName=KFWeap_Knife_Survivalist,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,bPhysicalMelee=true,MeleeHeadStart=(X=0.5,Y=0,Z=9),MeleeHeadEnd=(X=2.5,Y=0,Z=26.1),MeleeRadius=3.6)
    WeaponProfiles(118)=(WeaponClassName=KFWeap_Knife_Sharpshooter,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,bPhysicalMelee=true,MeleeHeadStart=(X=1.1,Y=0,Z=6),MeleeHeadEnd=(X=6.3,Y=0,Z=40.5),MeleeRadius=5)
    WeaponProfiles(119)=(WeaponClassName=KFWeap_Knife_Berserker,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,bPhysicalMelee=true,MeleeHeadStart=(X=0.1,Y=0,Z=7),MeleeHeadEnd=(X=-2,Y=0,Z=29),MeleeRadius=3.7)
    WeaponProfiles(120)=(WeaponClassName=KFWeap_Knife_Support,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,bPhysicalMelee=true,MeleeHeadStart=(X=-0.3,Y=0,Z=10),MeleeHeadEnd=(X=-1.4,Y=0,Z=29),MeleeRadius=3.3)
    WeaponProfiles(121)=(WeaponClassName=KFWeap_Knife_FieldMedic,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,bPhysicalMelee=true,MeleeHeadStart=(X=-0.2,Y=-0.1,Z=10),MeleeHeadEnd=(X=-0.3,Y=0,Z=22.1),MeleeRadius=1.5)
    WeaponProfiles(122)=(WeaponClassName=KFWeap_Knife_SWAT,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,bPhysicalMelee=true,MeleeHeadStart=(X=0.3,Y=-0.1,Z=5.5),MeleeHeadEnd=(X=-1,Y=-0.1,Z=20),MeleeRadius=2.8)
    WeaponProfiles(123)=(WeaponClassName=KFWeap_Knife_Demolitionist,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,bPhysicalMelee=true,MeleeHeadStart=(X=-1,Y=-0.2,Z=10.5),MeleeHeadEnd=(X=2,Y=0,Z=29),MeleeRadius=2.7)
    // Deployables: squeeze, swing and release the trigger to throw from the hand (VRDeployableHold); X/A + trigger detonates (SecondaryFireMode 5).
    WeaponProfiles(124)=(WeaponClassName=KFWeap_Thrown_C4,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,AlternateKind=2)
    WeaponProfiles(125)=(WeaponClassName=KFWeap_HRG_Warthog,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,AlternateKind=2)
    WeaponProfiles(126)=(WeaponClassName=KFWeap_AutoTurret,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,AlternateKind=2)
    WeaponProfiles(127)=(WeaponClassName=KFWeap_AssaultRifle_Doshinegun,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,AlternateKind=1,PrimaryModeLabel="AUTO",AlternateModeLabel="SEMI")
    WeaponProfiles(128)=(WeaponClassName=KFWeap_HVStormCannon,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true)
    // RAVEN-7 tomahawk: its own rig, KF2VRHands.VRTomahawkRig, whose takes
    // hold the authored right-hand grip (tools/raven7_grip.py). One-handed;
    // capsule in RW_Weapon space from the rig build (VRTomahawk.json
    // melee_capsule). MuzzleFlash is the model origin: remote avatars place
    // the RAVEN-7 attachment by it.
    WeaponProfiles(129)=(WeaponClassName=VRWeap_Tomahawk,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bOneHanded=true,bPhysicalMelee=true,MeleeHeadStart=(X=-9.9,Y=1.3,Z=29),MeleeHeadEnd=(X=14.7,Y=0.6,Z=33.4),MeleeRadius=3)
    // Same authored axe/hand fit; the additional trader axe owns another item.
    WeaponProfiles(130)=(WeaponClassName=VRWeap_TomahawkSecond,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bOneHanded=true,bPhysicalMelee=true,MeleeHeadStart=(X=-9.9,Y=1.3,Z=29),MeleeHeadEnd=(X=14.7,Y=0.6,Z=33.4),MeleeRadius=3)
    WeaponProfiles(131)=(WeaponClassName=BreacherDeadbolt,RootBone=DB_Root,IdleAnimation=Idle,bFirearm=true,bOneHanded=true,bWristEquipment=true)
    WeaponProfiles(132)=(WeaponClassName=BreacherRipcord,RootBone=RC_Root,IdleAnimation=Idle,bFirearm=true,bOneHanded=true,bWristEquipment=true)
    // HRG Blast Brawlers: button-driven stock melee (as Crovel). The stock
    // attack fires the shotgun blast and spends a shell; empty trigger reloads.
    WeaponProfiles(48)=(WeaponClassName=KFWeap_HRG_BlastBrawlers,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,bOneHanded=true,bPhysicalMelee=true,bPhysicalDualGauntlets=true,MeleeHeadStart=(X=29.6,Y=-9.5,Z=4.3),MeleeHeadEnd=(X=29.6,Y=9.4,Z=4.6),MeleeRadius=5.5)
    // Frost Fang: physical blade swings (stock bash damage/freeze); the trigger
    // keeps the stock shotgun. bFirearm prevents physical-melee input from
    // suppressing that shot; bPhysicalMelee retains the blade and guard.
    // Head capsule spans the underslung axe blade.
    WeaponProfiles(47)=(WeaponClassName=KFWeap_Rifle_FrostShotgunAxe,RootBone=RW_Weapon,IdleAnimation=Idle,SupportBone=RW_Weapon,MuzzleSocket=MuzzleFlash,bFirearm=true,bPhysicalMelee=true,MeleeHeadStart=(X=26,Y=0,Z=-10),MeleeHeadEnd=(X=48,Y=0,Z=-16),MeleeRadius=6.5)
    // The paired members add only ammunition bookkeeping; they override no
    // mesh, animation set or socket, so they keep their parent's authored grip.
    AuditedSubclasses(0)=(SubclassName=VRWeap_Paired9mm,ProfileClassName=KFWeap_Pistol_9mm)
    AuditedSubclasses(1)=(SubclassName=VRWeap_Paired1858,ProfileClassName=KFWeap_Revolver_Rem1858)
    AuditedSubclasses(2)=(SubclassName=VRWeap_PairedAF2011,ProfileClassName=KFWeap_Pistol_AF2011)
    AuditedSubclasses(3)=(SubclassName=VRWeap_PairedDeagle,ProfileClassName=KFWeap_Pistol_Deagle)
    AuditedSubclasses(4)=(SubclassName=VRWeap_PairedSW500,ProfileClassName=KFWeap_Revolver_SW500)
    AuditedSubclasses(5)=(SubclassName=VRWeap_PairedFlare,ProfileClassName=KFWeap_Pistol_Flare)
    AuditedSubclasses(6)=(SubclassName=VRWeap_PairedWinterbite,ProfileClassName=KFWeap_Pistol_HRGWinterbite)
    AuditedSubclasses(7)=(SubclassName=VRWeap_PairedG18C,ProfileClassName=KFWeap_Pistol_G18C)
    AuditedSubclasses(8)=(SubclassName=VRWeap_PairedChiappaRhino,ProfileClassName=KFWeap_Pistol_ChiappaRhino)
    AuditedSubclasses(9)=(SubclassName=VRWeap_Paired93R,ProfileClassName=KFWeap_HRG_93R)
    AuditedSubclasses(10)=(SubclassName=VRWeap_PairedColt1911,ProfileClassName=KFWeap_Pistol_Colt1911)
    AuditedSubclasses(11)=(SubclassName=VRWeap_PairedBuckshot,ProfileClassName=KFWeap_HRG_Revolver_Buckshot)
    AuditedSubclasses(12)=(SubclassName=VRWeap_PairedBladed,ProfileClassName=KFWeap_Pistol_Bladed)
    // Optional package alias only; this name does not load or enable its content.
    AuditedSubclasses(13)=(SubclassName=BreacherDeadbolt,ProfileClassName=BreacherDeadbolt)
    AuditedSubclasses(14)=(SubclassName=BreacherRipcord,ProfileClassName=BreacherRipcord)
    ControllerFitProfiles(0)=(ProfileId=Quest2,Label="QUEST 2 ANGLE",FirearmPitchDegrees=-8.6,FirearmYawDegrees=0.0,FirearmRollDegrees=0.0)
    Quest2WristOffset=(X=-6.0,Y=4.1,Z=0.7)
    ControllerFitProfiles(1)=(ProfileId=Neutral,Label="STRAIGHT",FirearmPitchDegrees=0.0,FirearmYawDegrees=0.0,FirearmRollDegrees=0.0)
    // Arizona Sunshine 2's hold: its PrimaryTrigger slot (60 degrees from the
    // raw pose) leaves the barrel 20.6 degrees below the OpenXR aim ray.
    ControllerFitProfiles(2)=(ProfileId=Relaxed,Label="RELAXED WRIST (AS2)",FirearmPitchDegrees=-20.6,FirearmYawDegrees=0.0,FirearmRollDegrees=0.0)
    JumpBindIndex=-1
    UseBindIndex=-1
    FloatingHandsMesh=SkeletalMesh'KF2VRHands.VRFloatingHands'
    FloatingHandsMaterial=MaterialInstanceConstant'CHR_1P_Arms_MAT.CHR_Master_1stP_Arms_MIC'
    RubPeriod=2.0
    RubIntensity=0.8
    RubMinSpeed=25
    RubMaxSpeed=300
    GhostMinGap=1.5
    GhostMinAngle=6
    GhostFadeRate=12
    GhostVisibility=0.35
    SupportSlideRate=20
    PrimarySlideStill=35
    PrimarySlideMove=25
    SlideSnap=4
    SupportSlideMinGap=10
    SupportSlideHeadGap=4
    ScytheSlideFar=55
    Hands(0)=(SupportOwner=-1)
    Hands(1)=(SupportOwner=-1)
    TickGroup=TG_PreAsyncWork
}
