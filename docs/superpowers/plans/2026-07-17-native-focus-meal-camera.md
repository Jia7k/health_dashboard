# Native Focus Meal Camera Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the meal camera entry with the approved Native Focus controls while preserving the existing sanitizer, consent, explicit-analysis, draft, and local-first behavior.

**Architecture:** Keep `UIImagePickerController` as the production camera owner and install a SwiftUI overlay through its public `cameraOverlayView` API. A small observable controller owns flash, camera-position, and one-shot capture state so it can be tested without camera hardware; fixture launches render the same overlay over a deterministic meal image.

**Tech Stack:** iOS 17+, SwiftUI, UIKit `UIImagePickerController`, PhotosUI, XCTest/XCUITest, SwiftData-compatible existing draft flow.

## Global Constraints

- The camera remains full-screen and portrait-only.
- Use only public `UIImagePickerController` behavior; never inspect or alter its private view hierarchy.
- Do not introduce an AVFoundation capture session, pinch zoom, tap-to-focus, manual exposure, lens selection, multi-shot capture, landscape UI, or an exact crop guarantee.
- A shutter tap captures once; a second tap is ignored after capture starts.
- Every interactive camera control is at least 44 by 44 points.
- Successful capture enters the existing `MealPhotoInput -> PhotoPreprocessor -> sanitized preview` path.
- The camera never analyzes, persists, or logs a meal automatically.
- Raw source images are never added to persistence.
- The simulator fixture is evidence for layout and accessibility only; hardware acceptance remains a physical-device check.
- Preserve the current dark, native, SF Symbol-based Good Day Guild visual language.
- Native Focus has no decorative scan animation; Reduce Motion therefore requires no alternate camera animation.

---

## File Map

- Create `ios-health-sync/MealCameraOverlayView.swift`: camera state controller, Native Focus overlay, and deterministic fixture camera.
- Modify `ios-health-sync/MealCaptureView.swift`: real picker overlay integration, fixture presentation, library handoff, unavailable-camera recovery, prepared-photo replacement, and explicit prepared-photo dismissal.
- Modify `ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift`: controller state and double-capture tests.
- Modify `ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift`: fixture camera, cancellation, prepared-photo, Dynamic Type, and visual QA tests.
- Modify `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`: add the new Swift file to the app target.
- Modify `ios-health-sync/README.md`: document fixture behavior and the separate physical-device camera gate.

### Task 1: Testable Native Focus Control State

**Files:**
- Create: `ios-health-sync/MealCameraOverlayView.swift`
- Modify: `ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `@MainActor final class MealCameraOverlayController: ObservableObject`
- Produces: `MealCameraOverlayController.FlashMode`
- Produces: `MealCameraOverlayController.CameraPosition`
- Produces: `struct MealCameraOverlayView: View`
- Consumed later by: `MealCameraPicker` and `FixtureMealCameraView`

- [ ] **Step 1: Write failing controller tests**

Add these tests to `MealAnalysisTests`:

```swift
@MainActor
func testNativeFocusControllerCyclesAvailableFlashAndSwitchesCamera() {
    var flashChanges: [MealCameraOverlayController.FlashMode] = []
    var cameraChanges: [MealCameraOverlayController.CameraPosition] = []
    let controller = MealCameraOverlayController(
        isFlashAvailable: true,
        canSwitchCamera: true,
        onClose: {},
        onChoosePhoto: {},
        onFlashModeChanged: { flashChanges.append($0) },
        onCameraPositionChanged: { cameraChanges.append($0) },
        onCapture: {}
    )

    controller.cycleFlash()
    controller.cycleFlash()
    controller.cycleFlash()
    controller.switchCamera()
    controller.switchCamera()

    XCTAssertEqual(flashChanges, [.auto, .on, .off])
    XCTAssertEqual(controller.flashMode, .off)
    XCTAssertEqual(cameraChanges, [.front, .rear])
    XCTAssertEqual(controller.cameraPosition, .rear)
}

@MainActor
func testNativeFocusControllerSuppressesSecondCaptureAndUnavailableControls() {
    var captureCount = 0
    var flashCount = 0
    var switchCount = 0
    let controller = MealCameraOverlayController(
        isFlashAvailable: false,
        canSwitchCamera: false,
        onClose: {},
        onChoosePhoto: {},
        onFlashModeChanged: { _ in flashCount += 1 },
        onCameraPositionChanged: { _ in switchCount += 1 },
        onCapture: { captureCount += 1 }
    )

    controller.cycleFlash()
    controller.switchCamera()
    controller.capture()
    controller.capture()

    XCTAssertEqual(flashCount, 0)
    XCTAssertEqual(switchCount, 0)
    XCTAssertEqual(captureCount, 1)
    XCTAssertTrue(controller.isCapturing)
}
```

- [ ] **Step 2: Run the tests and verify RED**

Run:

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testNativeFocusControllerCyclesAvailableFlashAndSwitchesCamera \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testNativeFocusControllerSuppressesSecondCaptureAndUnavailableControls
```

Expected: compilation fails because `MealCameraOverlayController` does not exist.

- [ ] **Step 3: Implement the minimal state controller**

Create `MealCameraOverlayView.swift` with this controller:

```swift
import SwiftUI
import UIKit

@MainActor
final class MealCameraOverlayController: ObservableObject {
    enum FlashMode: CaseIterable, Equatable, Sendable {
        case off
        case auto
        case on

        var next: FlashMode {
            switch self {
            case .off: .auto
            case .auto: .on
            case .on: .off
            }
        }

        var symbolName: String {
            switch self {
            case .off: "bolt.slash.fill"
            case .auto: "bolt.badge.a.fill"
            case .on: "bolt.fill"
            }
        }

        var accessibilityValue: String {
            switch self {
            case .off: "Off"
            case .auto: "Auto"
            case .on: "On"
            }
        }
    }

    enum CameraPosition: Equatable, Sendable {
        case rear
        case front

        var toggled: CameraPosition { self == .rear ? .front : .rear }
    }

    @Published private(set) var flashMode: FlashMode = .off
    @Published private(set) var cameraPosition: CameraPosition = .rear
    @Published private(set) var isCapturing = false
    @Published private(set) var isFlashAvailable: Bool
    let canSwitchCamera: Bool

    private let onClose: () -> Void
    private let onChoosePhoto: () -> Void
    private let onFlashModeChanged: (FlashMode) -> Void
    private let onCameraPositionChanged: (CameraPosition) -> Void
    private let onCapture: () -> Void

    init(
        isFlashAvailable: Bool,
        canSwitchCamera: Bool,
        onClose: @escaping () -> Void,
        onChoosePhoto: @escaping () -> Void,
        onFlashModeChanged: @escaping (FlashMode) -> Void,
        onCameraPositionChanged: @escaping (CameraPosition) -> Void,
        onCapture: @escaping () -> Void
    ) {
        self.isFlashAvailable = isFlashAvailable
        self.canSwitchCamera = canSwitchCamera
        self.onClose = onClose
        self.onChoosePhoto = onChoosePhoto
        self.onFlashModeChanged = onFlashModeChanged
        self.onCameraPositionChanged = onCameraPositionChanged
        self.onCapture = onCapture
    }

    func close() { onClose() }

    func choosePhoto() { onChoosePhoto() }

    func cycleFlash() {
        guard isFlashAvailable, !isCapturing else { return }
        flashMode = flashMode.next
        onFlashModeChanged(flashMode)
    }

    func switchCamera() {
        guard canSwitchCamera, !isCapturing else { return }
        cameraPosition = cameraPosition.toggled
        onCameraPositionChanged(cameraPosition)
    }

    func capture() {
        guard !isCapturing else { return }
        isCapturing = true
        onCapture()
    }

    func updateFlashAvailability(_ available: Bool) {
        isFlashAvailable = available
        if !available, flashMode != .off {
            flashMode = .off
            onFlashModeChanged(.off)
        }
    }
}
```

- [ ] **Step 4: Run the focused tests and verify GREEN**

Before running, add `MealCameraOverlayView.swift` to the main app group and app target's `PBXSourcesBuildPhase` with unique PBX file/build references. Do not add it to either test target.

Run the command from Step 2.

Expected: both tests pass.

- [ ] **Step 5: Add the Native Focus SwiftUI overlay**

Append the following focused views to `MealCameraOverlayView.swift`:

```swift
struct MealCameraOverlayView: View {
    @ObservedObject var controller: MealCameraOverlayController

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [8, 8]))
                .padding(.horizontal, 28)
                .padding(.vertical, 150)
                .accessibilityHidden(true)

            VStack(spacing: 16) {
                HStack {
                    cameraButton(
                        symbol: "xmark",
                        label: "Close camera",
                        identifier: "mealCamera.close",
                        action: controller.close
                    )
                    Spacer()
                    cameraButton(
                        symbol: controller.flashMode.symbolName,
                        label: "Flash mode",
                        identifier: "mealCamera.flash",
                        disabled: !controller.isFlashAvailable || controller.isCapturing,
                        action: controller.cycleFlash
                    )
                    .accessibilityValue(controller.flashMode.accessibilityValue)
                }

                Text("Keep the whole plate visible")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.58), in: Capsule())
                    .accessibilityIdentifier("mealCamera.instruction")

                Spacer()

                HStack(alignment: .center) {
                    cameraButton(
                        symbol: "photo.on.rectangle",
                        label: "Choose photo",
                        identifier: "mealCamera.library",
                        disabled: controller.isCapturing,
                        action: controller.choosePhoto
                    )

                    Spacer()

                    Button(action: controller.capture) {
                        ZStack {
                            Circle()
                                .stroke(.white, lineWidth: 5)
                                .frame(width: 76, height: 76)
                            Circle()
                                .fill(.white)
                                .frame(width: 62, height: 62)
                        }
                        .frame(width: 88, height: 88)
                    }
                    .buttonStyle(.plain)
                    .disabled(controller.isCapturing)
                    .accessibilityLabel("Take meal photo")
                    .accessibilityIdentifier("mealCamera.shutter")

                    Spacer()

                    cameraButton(
                        symbol: "arrow.triangle.2.circlepath.camera.fill",
                        label: "Switch camera",
                        identifier: "mealCamera.switch",
                        disabled: !controller.canSwitchCamera || controller.isCapturing,
                        action: controller.switchCamera
                    )
                }
            }
            .padding(.horizontal, 20)
            .safeAreaPadding(.top, 8)
            .safeAreaPadding(.bottom, 16)
        }
        .foregroundStyle(.white)
    }

    private func cameraButton(
        symbol: String,
        label: String,
        identifier: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .frame(width: 48, height: 48)
                .background(.black.opacity(0.58), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}
```

- [ ] **Step 6: Commit the independently testable controller and overlay**

```bash
git add \
  ios-health-sync/MealCameraOverlayView.swift \
  ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift \
  ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: add native meal camera controls"
```

### Task 2: Production Picker and Deterministic Fixture Integration

**Files:**
- Modify: `ios-health-sync/MealCameraOverlayView.swift`
- Modify: `ios-health-sync/MealCaptureView.swift:626-730`
- Modify: `ios-health-sync/MealCaptureView.swift:1206-1285`
- Modify: `ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift`

**Interfaces:**
- Consumes: `MealCameraOverlayController`, `MealCameraOverlayView`
- Produces: `FixtureMealCameraView`
- Changes: `MealCameraPicker` adds `onChoosePhoto: () -> Void`
- Preserves: `onCapture`, `onFailure`, and `onCancel`

- [ ] **Step 1: Write a failing fixture-camera UI test**

Add this test to `MealCaptureSmokeTests`:

```swift
func testNativeFocusFixtureSupportsCancelLibraryAndCaptureWithoutLogging() {
    let app = launchFixture(resetAIState: true)
    app.tabBars.buttons["Meal"].tap()
    app.buttons["Take Photo"].tap()

    for identifier in [
        "mealCamera.close",
        "mealCamera.flash",
        "mealCamera.instruction",
        "mealCamera.library",
        "mealCamera.shutter",
        "mealCamera.switch"
    ] {
        XCTAssertTrue(app.descendants(matching: .any)[identifier].waitForExistence(timeout: 3))
    }

    app.buttons["mealCamera.close"].tap()
    XCTAssertTrue(app.navigationBars["Meal Photo"].waitForExistence(timeout: 3))
    app.tabBars.buttons["Today"].tap()
    XCTAssertEqual(app.staticTexts["fuel.calories"].label, "0 kcal")
    XCTAssertFalse(app.buttons["Meal draft waiting for review"].exists)

    app.tabBars.buttons["Meal"].tap()
    app.buttons["Take Photo"].tap()
    app.buttons["mealCamera.shutter"].tap()
    XCTAssertTrue(app.otherElements["mealCapture.photo"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
}
```

- [ ] **Step 2: Run the UI test and verify RED**

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testNativeFocusFixtureSupportsCancelLibraryAndCaptureWithoutLogging
```

Expected: the fixture `Take Photo` path does not present Native Focus controls.

- [ ] **Step 3: Add the deterministic fixture camera**

Append to `MealCameraOverlayView.swift`:

```swift
struct FixtureMealCameraView: View {
    private let jpegData: Data
    @StateObject private var controller: MealCameraOverlayController

    init(
        jpegData: Data,
        onCapture: @escaping (MealPhotoInput) -> Void,
        onChoosePhoto: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.jpegData = jpegData
        _controller = StateObject(wrappedValue: MealCameraOverlayController(
            isFlashAvailable: false,
            canSwitchCamera: true,
            onClose: onCancel,
            onChoosePhoto: onChoosePhoto,
            onFlashModeChanged: { _ in },
            onCameraPositionChanged: { _ in },
            onCapture: { onCapture(.encodedData(jpegData)) }
        ))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = UIImage(data: jpegData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
                    .clipped()
                    .accessibilityHidden(true)
            }
            MealCameraOverlayView(controller: controller)
        }
        .preferredColorScheme(.dark)
    }
}
```

- [ ] **Step 4: Present the same controls for fixture and production paths**

In `MealCaptureView`, add `@State private var opensPhotoPickerAfterCamera = false`. Keep one `showsCamera` cover, select the implementation from `fixtureJPEG`, and open Photos only from the cover's dismissal callback:

```swift
.fullScreenCover(
    isPresented: $showsCamera,
    onDismiss: openQueuedPhotoPicker
) {
    if let fixtureJPEG {
        FixtureMealCameraView(
            jpegData: fixtureJPEG,
            onCapture: finishCameraCapture,
            onChoosePhoto: handOffCameraToLibrary,
            onCancel: { showsCamera = false }
        )
    } else {
        MealCameraPicker(
            onCapture: finishCameraCapture,
            onFailure: { error in
                showsCamera = false
                errorMessage = MealDraftPublicMessage.captureError(error)
            },
            onChoosePhoto: handOffCameraToLibrary,
            onCancel: { showsCamera = false }
        )
    }
}
```

Add these helpers:

```swift
private func finishCameraCapture(_ input: MealPhotoInput) {
    showsCamera = false
    startPreparation(input)
}

private func handOffCameraToLibrary() {
    opensPhotoPickerAfterCamera = true
    showsCamera = false
}

private func openQueuedPhotoPicker() {
    guard opensPhotoPickerAfterCamera else { return }
    opensPhotoPickerAfterCamera = false
    showsPhotoPicker = true
}
```

- [ ] **Step 5: Install the public overlay in `MealCameraPicker`**

Change `MealCameraPicker` to accept `onChoosePhoto`, retain a hosting controller in its coordinator, disable system controls, and configure the public picker properties:

```swift
struct MealCameraPicker: UIViewControllerRepresentable {
    let onCapture: (MealPhotoInput) -> Void
    let onFailure: (Error) -> Void
    let onChoosePhoto: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onCapture: onCapture,
            onFailure: onFailure,
            onChoosePhoto: onChoosePhoto,
            onCancel: onCancel
        )
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.mediaTypes = [UTType.image.identifier]
        picker.allowsEditing = false
        picker.cameraDevice = .rear
        picker.cameraFlashMode = .off
        picker.showsCameraControls = false
        picker.delegate = context.coordinator

        let controller = MealCameraOverlayController(
            isFlashAvailable: UIImagePickerController.isFlashAvailable(for: .rear),
            canSwitchCamera: UIImagePickerController.isCameraDeviceAvailable(.front),
            onClose: onCancel,
            onChoosePhoto: onChoosePhoto,
            onFlashModeChanged: { [weak picker] mode in
                picker?.cameraFlashMode = mode.uiKitMode
            },
            onCameraPositionChanged: { [weak picker, weak coordinator = context.coordinator] position in
                let device = position.uiKitDevice
                guard UIImagePickerController.isCameraDeviceAvailable(device) else { return }
                picker?.cameraDevice = device
                coordinator?.overlayController?.updateFlashAvailability(
                    UIImagePickerController.isFlashAvailable(for: device)
                )
            },
            onCapture: { [weak picker] in picker?.takePicture() }
        )
        let host = UIHostingController(rootView: MealCameraOverlayView(controller: controller))
        host.view.backgroundColor = .clear
        host.view.frame = picker.view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        picker.addChild(host)
        picker.cameraOverlayView = host.view
        host.didMove(toParent: picker)
        context.coordinator.overlayController = controller
        context.coordinator.overlayHost = host
        return picker
    }

    func updateUIViewController(_: UIImagePickerController, context _: Context) {}

    static func dismantleUIViewController(
        _ picker: UIImagePickerController,
        coordinator: Coordinator
    ) {
        picker.cameraOverlayView = nil
        picker.delegate = nil
        coordinator.overlayHost?.willMove(toParent: nil)
        coordinator.overlayHost?.removeFromParent()
        coordinator.overlayController = nil
        coordinator.overlayHost = nil
    }
}
```

Add internal mappings in `MealCameraOverlayView.swift`:

```swift
extension MealCameraOverlayController.FlashMode {
    var uiKitMode: UIImagePickerController.CameraFlashMode {
        switch self {
        case .off: .off
        case .auto: .auto
        case .on: .on
        }
    }
}

extension MealCameraOverlayController.CameraPosition {
    var uiKitDevice: UIImagePickerController.CameraDevice {
        self == .rear ? .rear : .front
    }
}
```

Update `Coordinator` with:

```swift
var overlayController: MealCameraOverlayController?
var overlayHost: UIHostingController<MealCameraOverlayView>?
let onChoosePhoto: () -> Void
```

Keep the existing image result conversion and cancel delegate methods unchanged.

- [ ] **Step 6: Run the focused unit and UI tests**

Run the commands from Task 1 Step 2 and Task 2 Step 2.

Expected: all selected tests pass.

- [ ] **Step 7: Commit picker integration**

```bash
git add ios-health-sync/MealCameraOverlayView.swift ios-health-sync/MealCaptureView.swift ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift
git commit -m "feat: integrate native focus meal camera"
```

### Task 3: Prepared-Photo Hierarchy and Explicit Recovery

**Files:**
- Modify: `ios-health-sync/MealCaptureView.swift:626-1020`
- Modify: `ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift`

**Interfaces:**
- Preserves: explicit `Analyze Meal`, current consent, `Manual Entry`, and sanitizer callbacks
- Produces UI identifiers: `mealCapture.replacePhoto`, `mealCapture.discardPreparedPhoto`

- [ ] **Step 1: Write failing prepared-photo recovery tests**

Add:

```swift
func testPreparedPhotoCollapsesSourcesAndRequiresExplicitDiscard() {
    let app = launchFixture(resetAIState: true)
    openFixturePhoto(in: app)
    XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
    app.buttons["Not now"].tap()

    XCTAssertFalse(app.otherElements["mealCapture.sources"].exists)
    XCTAssertTrue(app.buttons["mealCapture.replacePhoto"].exists)
    app.navigationBars["Meal Photo"].buttons["Close"].tap()

    XCTAssertTrue(app.buttons["Discard Photo"].waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["Keep Editing"].exists)
    app.buttons["Keep Editing"].tap()
    XCTAssertTrue(app.otherElements["mealCapture.photo"].exists)

    app.navigationBars["Meal Photo"].buttons["Close"].tap()
    app.buttons["Discard Photo"].tap()
    XCTAssertFalse(app.navigationBars["Meal Photo"].waitForExistence(timeout: 2))
    XCTAssertEqual(app.staticTexts["fuel.calories"].label, "0 kcal")
}

func testReplacingPreparedPhotoReturnsToExplicitSourceChoice() {
    let app = launchFixture(resetAIState: true)
    openFixturePhoto(in: app)
    XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
    app.buttons["Not now"].tap()
    app.buttons["mealCapture.replacePhoto"].tap()

    XCTAssertTrue(app.buttons["Take New Photo"].waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["Choose Different Photo"].exists)
    XCTAssertTrue(app.buttons["Cancel"].exists)
}

func testReplacementCameraCancellationKeepsPreparedPhoto() {
    let app = launchFixture(resetAIState: true)
    openFixturePhoto(in: app)
    XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
    app.buttons["Not now"].tap()
    app.buttons["mealCapture.replacePhoto"].tap()
    app.buttons["Take New Photo"].tap()
    app.buttons["mealCamera.close"].tap()

    XCTAssertTrue(app.otherElements["mealCapture.photo"].waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["mealCapture.replacePhoto"].exists)
}
```

- [ ] **Step 2: Run the new tests and verify RED**

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testPreparedPhotoCollapsesSourcesAndRequiresExplicitDiscard \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testReplacingPreparedPhotoReturnsToExplicitSourceChoice \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testReplacementCameraCancellationKeepsPreparedPhoto
```

Expected: source controls remain visible and closing discards the prepared photo without confirmation.

- [ ] **Step 3: Collapse sources and add explicit replacement**

Change the capture stack to show `sourceBand` only before a source is prepared:

```swift
LazyVStack(spacing: 1) {
    if workflow.draft == nil, preparation.photo == nil, !preparation.isProcessing {
        sourceBand
    }
    photoBand
    noteBand
    actionBand
}
```

Update `testRestoredFailedDraftShowsExactPhotoAndNoteAndLocksReplacementInputs` to assert `mealCapture.sources` is absent for a persisted draft instead of asserting three disabled source buttons.

Inside the prepared-photo branch of `photoBand`, add:

```swift
Button {
    showsReplacePhotoOptions = true
} label: {
    Label("Replace Photo", systemImage: "arrow.triangle.2.circlepath.camera")
        .frame(maxWidth: .infinity, minHeight: 44)
}
.buttonStyle(.bordered)
.accessibilityIdentifier("mealCapture.replacePhoto")
```

Add a replacement dialog:

```swift
.confirmationDialog(
    "Replace prepared photo?",
    isPresented: $showsReplacePhotoOptions,
    titleVisibility: .visible
) {
    Button("Take New Photo") {
        open(.camera)
    }
    Button("Choose Different Photo") {
        open(.library)
    }
    Button("Cancel", role: .cancel) {}
} message: {
    Text("The current sanitized photo will be removed. Your optional note stays in place.")
}
```

- [ ] **Step 4: Preserve the current sanitized photo until replacement succeeds**

Extend `MealPhotoPreparation.Request` with `preservesCurrentPhoto: Bool`, add a matching defaulted parameter to both `prepare` overloads, and change request start behavior to:

```swift
if !preservesCurrentPhoto {
    photo = nil
}
isProcessing = true
```

On successful sanitization, replace `photo`. On failure, leave the prior `photo` untouched. Remove the eager `preparation.cancelAndClear()` from `load(_:)`; pass `preservesCurrentPhoto: preparation.photo != nil` from both library and camera replacement paths.

Add this failing-first unit test before production changes:

```swift
@MainActor
func testFailedPhotoReplacementKeepsPreviouslyPreparedPhoto() async throws {
    let preprocessor = SequencedPhotoPreprocessor(results: [
        .success(SanitizedMealPhoto(
            jpegData: Data([0x01]),
            pixelWidth: 1,
            pixelHeight: 1,
            mimeType: "image/jpeg"
        )),
        .failure(PhotoPreprocessingError.invalidImage)
    ])
    let preparation = MealPhotoPreparation(preprocessor: preprocessor)
    preparation.prepare(Data([0x01]))
    try await waitUntil { preparation.photo?.jpegData == Data([0x01]) }

    preparation.prepare(
        Data([0x02]),
        preservesCurrentPhoto: true
    )
    try await waitUntil { !preparation.isProcessing }

    XCTAssertEqual(preparation.photo?.jpegData, Data([0x01]))
}
```

Implement `SequencedPhotoPreprocessor` as a locked `PhotoPreprocessing` test helper that removes and returns/throws the first stored `Result`.

- [ ] **Step 5: Require explicit dismissal of an unsubmitted prepared photo**

Add `showsPreparedPhotoCloseOptions` state. In `requestDraftExit`, handle a prepared photo after the persisted-draft branch:

```swift
private func requestDraftExit(_ destination: MealDraftExitDestination) {
    if workflow.draft != nil {
        draftExitDestination = destination
        showsDraftCloseOptions = true
        return
    }
    if preparation.photo != nil {
        draftExitDestination = destination
        showsPreparedPhotoCloseOptions = true
        return
    }
    completeDraftExit(destination)
}
```

Add:

```swift
.confirmationDialog(
    "Discard prepared photo?",
    isPresented: $showsPreparedPhotoCloseOptions,
    titleVisibility: .visible
) {
    Button("Discard Photo", role: .destructive) {
        preparation.cancelAndClear()
        completeDraftExit()
    }
    Button("Keep Editing", role: .cancel) {
        cancelDraftExit()
    }
} message: {
    Text("The sanitized photo has not been analyzed or logged.")
}
.interactiveDismissDisabled(workflow.draft != nil || preparation.photo != nil)
```

- [ ] **Step 6: Add actionable camera permission and unavailable recovery**

Import `AVFoundation` only for camera authorization status; do not create or manage an `AVCaptureSession`. The fixture path bypasses authorization. Route `.camera` to:

```swift
private func openCamera() {
    if fixtureJPEG != nil {
        showsCamera = true
        return
    }
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .denied, .restricted:
        showsCameraAccessRecovery = true
    case .authorized, .notDetermined:
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            showsCameraUnavailable = true
            return
        }
        showsCamera = true
    @unknown default:
        showsCameraUnavailable = true
    }
}
```

Add an access-recovery alert:

```swift
.alert("Camera access needed", isPresented: $showsCameraAccessRecovery) {
    Button("Open Settings") {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
    Button("Choose Photo") { showsPhotoPicker = true }
    Button("Manual Entry") { useManualEntry() }
    Button("Cancel", role: .cancel) {}
} message: {
    Text("Allow camera access in Settings, choose a photo, or log the meal manually.")
}
```

Add the unavailable alert:

```swift
.alert("Camera unavailable", isPresented: $showsCameraUnavailable) {
    Button("Choose Photo") { showsPhotoPicker = true }
    Button("Manual Entry") { useManualEntry() }
    Button("Cancel", role: .cancel) {}
} message: {
    Text("Use a photo from your library or log the meal manually.")
}
```

Production permission denial remains owned by the system picker. The README physical-device gate must verify denial/recovery behavior on an iPhone.

- [ ] **Step 7: Announce sanitizer and analysis state changes**

When preparation succeeds, post `UIAccessibility.post(notification: .announcement, argument: "Photo ready for analysis")`. When analysis starts, fails, or reaches review, announce `Analyzing`, the curated failure title, or `Meal estimate ready for review`. Keep these announcements on the main actor and do not expose raw errors.

- [ ] **Step 8: Run the focused recovery tests and the existing consent test**

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testPreparedPhotoCollapsesSourcesAndRequiresExplicitDiscard \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testReplacingPreparedPhotoReturnsToExplicitSourceChoice \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testReplacementCameraCancellationKeepsPreparedPhoto \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testFixturePhotoRequiresDisclosureAndDeclineKeepsManualEntryAvailable \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testFailedPhotoReplacementKeepsPreviouslyPreparedPhoto
```

Expected: all selected tests pass and `Analyze Meal` remains explicit.

- [ ] **Step 9: Commit prepared-photo recovery**

```bash
git add ios-health-sync/MealCaptureView.swift ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift
git commit -m "feat: refine prepared meal photo flow"
```

### Task 4: Accessibility QA and Camera Documentation

**Files:**
- Modify: `ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift`
- Modify: `ios-health-sync/README.md`

**Interfaces:**
- Verifies `MealCameraOverlayView.swift` remains in the app target only
- Preserves the existing unit and UI test targets

- [ ] **Step 1: Verify source membership**

Confirm the project contains unique PBX entries equivalent to:

```text
3D4000012C54001400000001 /* MealCameraOverlayView.swift in Sources */
3D4000022C54001400000001 /* MealCameraOverlayView.swift */
```

The file reference must remain a child of the main app group and the build-file reference must remain in the app target's `PBXSourcesBuildPhase`. It must not appear in either test target.

- [ ] **Step 2: Extend visual QA at standard and Accessibility XXXL**

Update `testTask5CaptureAndConsentVisualQA` so `captureVisualQA` opens `Take Photo` before the consent path and writes:

```text
/private/tmp/native-focus-camera-standard.png
/private/tmp/native-focus-camera-ax3.png
/private/tmp/native-focus-prepared-standard.png
/private/tmp/native-focus-prepared-ax3.png
```

Before each screenshot, assert all five actionable camera identifiers exist and the shutter is hittable. At AX XXXL, assert close, library, shutter, and switch remain reachable; the instruction may wrap but must not clip.

- [ ] **Step 3: Document the fixture and physical-device gate**

Add a README subsection stating:

```markdown
### Native Focus meal camera

Fixture launches render the production Native Focus overlay over a deterministic local image when **Take Photo** is selected. This verifies layout, explicit capture, accessibility identifiers, sanitizer handoff, consent, and explicit analysis without claiming camera-hardware coverage.

On a physical iPhone, verify first permission, denial recovery, close without capture, library handoff, supported flash states, front/rear switching, one successful capture, double-shutter suppression, background interruption, and VoiceOver labels. Record pass/fail only; do not retain personal meal images.
```

- [ ] **Step 4: Run camera-focused verification**

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testNativeFocusControllerCyclesAvailableFlashAndSwitchesCamera \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testNativeFocusControllerSuppressesSecondCaptureAndUnavailableControls \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testNativeFocusFixtureSupportsCancelLibraryAndCaptureWithoutLogging \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testPreparedPhotoCollapsesSourcesAndRequiresExplicitDiscard \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testReplacingPreparedPhotoReturnsToExplicitSourceChoice

xcodebuild \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath /private/tmp/HabitHealthSyncCameraBuild \
  build \
  CODE_SIGNING_ALLOWED=NO \
  SWIFT_STRICT_CONCURRENCY=complete

plutil -lint \
  ios-health-sync/Info.plist \
  ios-health-sync/HabitHealthSync.entitlements \
  ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj

git diff --check
```

Expected: selected tests pass, the generic device build exits 0, all plist checks report `OK`, and `git diff --check` prints nothing.

- [ ] **Step 5: Commit camera completion**

```bash
git add \
  ios-health-sync/MealCameraOverlayView.swift \
  ios-health-sync/MealCaptureView.swift \
  ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift \
  ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift \
  ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj \
  ios-health-sync/README.md
git commit -m "feat: complete native focus meal camera"
```

## Camera Acceptance Checkpoint

Before starting the nutrition-review plan:

- The fixture Native Focus UI is visually approved at standard and Accessibility XXXL sizes.
- Camera cancellation and prepared-photo dismissal do not create a draft or change Fuel.
- Capture still reaches the sanitizer before consent.
- Analysis still requires an explicit `Analyze Meal` tap.
- The generic iOS device build passes.
- Physical-device camera behavior remains recorded as pending until it is actually tested on an iPhone.
