import Combine
import RealityKit
import SwiftUI
import UIKit

enum CarDoor: String, CaseIterable, Identifiable {
    case frontLeft
    case frontRight
    case rearLeft
    case rearRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .frontLeft: return "左前"
        case .frontRight: return "右前"
        case .rearLeft: return "左后"
        case .rearRight: return "右后"
        }
    }

    var nodeName: String {
        switch self {
        case .frontLeft: return "w206_door_FL"
        case .frontRight: return "w206_door_FR"
        case .rearLeft: return "w206_door_RL_sedan"
        case .rearRight: return "w206_door_RR_sedan"
        }
    }

    var openingAngle: Float {
        switch self {
        case .frontLeft, .rearLeft: return -.pi / 3
        case .frontRight, .rearRight: return .pi / 3
        }
    }
}

final class VehicleDoorController: ObservableObject {
    @Published private(set) var openDoors: Set<CarDoor> = []
    @Published private(set) var isLoaded = false
    @Published private(set) var errorMessage: String?

    private weak var sceneView: ARView?
    private var modelAnchor: AnchorEntity?
    private var doorEntities: [CarDoor: Entity] = [:]
    private var closedTransforms: [CarDoor: Transform] = [:]
    private var loadCancellable: AnyCancellable?
    private var isLoading = false

    func attach(to sceneView: ARView) {
        let isNewScene = self.sceneView !== sceneView
        self.sceneView = sceneView
        if isNewScene, let modelAnchor = modelAnchor {
            modelAnchor.removeFromParent()
            sceneView.scene.addAnchor(modelAnchor)
        } else {
            loadModelIfNeeded()
        }
    }

    func toggle(_ door: CarDoor, animated: Bool) {
        guard isLoaded else { return }
        let shouldOpen = !openDoors.contains(door)
        animate(door, open: shouldOpen, animated: animated)
        if shouldOpen {
            openDoors.insert(door)
        } else {
            openDoors.remove(door)
        }
    }

    func setAll(open: Bool, animated: Bool) {
        guard isLoaded else { return }
        for door in CarDoor.allCases where openDoors.contains(door) != open {
            animate(door, open: open, animated: animated)
        }
        openDoors = open ? Set(CarDoor.allCases) : []
    }

    private func loadModelIfNeeded() {
        guard !isLoading, !isLoaded else { return }
        isLoading = true
        errorMessage = nil

        loadCancellable = Entity.loadAsync(
            named: "mercedes_benz_w206_c220_fixed",
            in: Bundle.main
        )
        .receive(on: DispatchQueue.main)
        .sink(
            receiveCompletion: { [weak self] completion in
                self?.isLoading = false
                if case .failure(let error) = completion {
                    self?.errorMessage = "3D 模型加载失败：\(error.localizedDescription)"
                }
            },
            receiveValue: { [weak self] model in
                guard let self = self, let sceneView = self.sceneView else { return }
                var missingDoors: [String] = []
                for door in CarDoor.allCases {
                    if let entity = model.findEntity(named: door.nodeName) {
                        self.doorEntities[door] = entity
                        self.closedTransforms[door] = entity.transform
                    } else {
                        missingDoors.append(door.nodeName)
                    }
                }
                guard missingDoors.isEmpty else {
                    self.errorMessage = "缺少车门节点：\(missingDoors.joined(separator: ", "))"
                    return
                }

                let anchor = AnchorEntity(world: .zero)
                anchor.addChild(model)

                let keyLight = DirectionalLight()
                keyLight.light.intensity = 1800
                keyLight.position = [2.5, 4.0, 3.0]
                keyLight.look(at: [0, 0.6, 0], from: keyLight.position, relativeTo: nil)
                anchor.addChild(keyLight)

                sceneView.scene.addAnchor(anchor)
                self.modelAnchor = anchor
                self.isLoaded = true
            }
        )
    }

    private func animate(_ door: CarDoor, open: Bool, animated: Bool) {
        guard let entity = doorEntities[door], let closed = closedTransforms[door] else { return }
        var target = closed
        if open {
            let hingeRotation = simd_quatf(angle: door.openingAngle, axis: [0, 1, 0])
            target.rotation = hingeRotation * closed.rotation
        }

        entity.stopAllAnimations()
        if animated {
            entity.move(
                to: target,
                relativeTo: entity.parent,
                duration: 0.7,
                timingFunction: .easeInOut
            )
        } else {
            entity.transform = target
        }
    }

    deinit {
        loadCancellable?.cancel()
    }
}

struct VehicleSceneView: UIViewRepresentable {
    @ObservedObject var controller: VehicleDoorController

    func makeUIView(context: Context) -> ARView {
        let sceneView = ARView(
            frame: .zero,
            cameraMode: .nonAR,
            automaticallyConfigureSession: false
        )
        sceneView.backgroundColor = .clear
        sceneView.isOpaque = false
        sceneView.isUserInteractionEnabled = false
        sceneView.environment.background = .color(.clear)
        sceneView.environment.lighting.intensityExponent = 1.2

        let camera = PerspectiveCamera()
        // 保持原机位方向与注视点不变，，让车身铺满卡片
        // 0.75 约为 1.33 倍，0.42 约为 1.8 倍；调小更放大，调大更缩小
        let cameraTarget = SIMD3<Float>(0, 0.62, 0)
        let baseCameraPosition = SIMD3<Float>(3.5, 2.2, 4.0)
        let cameraDistanceScale: Float = 0.42
        let cameraPosition = cameraTarget + (baseCameraPosition - cameraTarget) * cameraDistanceScale
        camera.look(at: cameraTarget, from: cameraPosition, relativeTo: nil)
        let cameraAnchor = AnchorEntity(world: .zero)
        cameraAnchor.addChild(camera)
        sceneView.scene.addAnchor(cameraAnchor)

        controller.attach(to: sceneView)
        return sceneView
    }

    func updateUIView(_ uiView: ARView, context: Context) {}
}
