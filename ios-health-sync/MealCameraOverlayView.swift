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
                GeometryReader { proxy in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
            MealCameraOverlayView(controller: controller)
        }
        .preferredColorScheme(.dark)
    }
}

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
