// All @_silgen_name'd private bindings live here. macOS 메이저 업데이트 시
// 이 파일 하나만 검증하면 됨. 시그니처 레퍼런스: yabai src/misc/extern.h,
// AltTab Window+Focus.swift.
//
// 심볼은 SkyLight.framework / CoreGraphics / HIServices 의 비공개 영역에
// 있고, 런타임 시 dyld 가 알아서 resolve 해줌 (별도 framework 링크 불필요 —
// 검증됨).

import ApplicationServices
import CoreGraphics
import Foundation

typealias CGSConnectionID = Int32

@_silgen_name("CGSMainConnectionID")
func CGSMainConnectionID() -> CGSConnectionID

@_silgen_name("CGSCopyManagedDisplaySpaces")
func CGSCopyManagedDisplaySpaces(_ cid: CGSConnectionID) -> CFArray

@_silgen_name("CGSSpaceCopyOwners")
func CGSSpaceCopyOwners(_ cid: CGSConnectionID, _ sid: UInt64) -> CFArray

@_silgen_name("CGSGetActiveSpace")
func CGSGetActiveSpace(_ cid: CGSConnectionID) -> UInt64

/// Switch the given display to the target space. Display arg is the UUID
/// string returned by `CGSCopyManagedDisplayForSpace`. EMPIRICAL CAVEAT:
/// works reliably for fullscreen/tile but on recent macOS (Sonoma+) it
/// often returns ok yet doesn't actually switch for user/desktop spaces.
/// Combine with NSRunningApplication.activate for desktop spaces.
@_silgen_name("CGSManagedDisplaySetCurrentSpace")
func CGSManagedDisplaySetCurrentSpace(_ cid: CGSConnectionID, _ display: CFString, _ space: UInt64) -> OSStatus

/// Per-space display UUID lookup. yabai uses this instead of pulling the
/// "Display Identifier" key from CGSCopyManagedDisplaySpaces output, because
/// the per-space lookup yields the correct UUID even on multi-display rigs
/// where a space's display can differ from "the first display we saw".
@_silgen_name("CGSCopyManagedDisplayForSpace")
func CGSCopyManagedDisplayForSpace(_ cid: CGSConnectionID, _ sid: UInt64) -> CFString?

/// Map window IDs → space IDs they belong to. Used to find an app whose
/// window lives on the target desktop space, so we can activate that app
/// and let macOS auto-switch (the same mechanism fullscreen apps use).
/// Mask 0x7 = current+other+visible (yabai convention).
@_silgen_name("CGSCopySpacesForWindows")
func CGSCopySpacesForWindows(_ cid: CGSConnectionID, _ mask: Int32, _ wids: CFArray) -> CFArray

/// Reverse-map an AX window element to its CGWindowID. There's no public API
/// to go AXUIElement → CGWindowID, but this private HIServices function does
/// it. Used to match the AX window we want to raise against the CGWindowID
/// we found via CGWindowListCopyWindowInfo. AltTab uses the same symbol.
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

// CGSSpaceSetCompatID was tested for yabai-style space swap on macOS Sonoma+
// and confirmed dead (calls succeed but have no effect — known SkyLight
// regression that requires SIP partial disable to bypass). Removed; jump
// path now goes through BTT's webserver action instead, which doesn't need
// any reorder trick.
