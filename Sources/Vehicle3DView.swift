import Combine
import RealityKit
import SwiftUI
import UIKit
import simd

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
    private var loadedModel: Entity?
    private var camera: PerspectiveCamera?
    private var cameraAnchor: AnchorEntity?
    private var doorEntities: [CarDoor: Entity] = [:]
    private var closedTransforms: [CarDoor: Transform] = [:]
    private var loadCancellable: AnyCancellable?
    private var isLoading = false
    private var lastFitSize: CGSize = .zero

    func attach(to sceneView: ARView) {
        let isNewScene = self.sceneView !== sceneView
        self.sceneView = sceneView
        if isNewScene, let modelAnchor = modelAnchor {
            modelAnchor.removeFromParent()
            sceneView.scene.addAnchor(modelAnchor)
            if let cameraAnchor = cameraAnchor {
                cameraAnchor.removeFromParent()
                sceneView.scene.addAnchor(cameraAnchor)
            }
        } else {
            loadModelIfNeeded()
        }
    }

    func configureCamera(_ camera: PerspectiveCamera, anchor: AnchorEntity) {
        self.camera = camera
        cameraAnchor = anchor
    }

    /// ARView 完成布局后才拿到真实画面尺寸，此时按实际宽高重新适配相机。
    func viewDidLayout(_ size: CGSize) {
        guard size.width > 0, size.height > 0,
              size != lastFitSize,
              let model = loadedModel else { return }
        lastFitSize = size
        fitCameraToModel(model)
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
                           
                // 主光与相机同侧（车身右前），照亮镜头可见的车身侧面与前脸。
                let keyLight = DirectionalLight()
                keyLight.light.intensity = 1800
                keyLight.position = [-2.5, 4.0, 3.0]
                keyLight.look(at: [0, 0.6, 0], from: keyLight.position, relativeTo: nil)
                anchor.addChild(keyLight)
            
                // 对侧补光，避免车身暗部完全死黑，保留车身线条。
                let fillLight = DirectionalLight()
                fillLight.light.intensity = 600
                fillLight.position = [3.0, 2.0, -2.0]
                fillLight.look(at: [0, 0.6, 0], from: fillLight.position, relativeTo: nil)
                anchor.addChild(fillLight)

                sceneView.scene.addAnchor(anchor)
                self.modelAnchor = anchor
                self.loadedModel = model
                self.isLoaded = true
                if self.lastFitSize == .zero {
                    // 布局尚未回调时先用当前 bounds （或默认尺寸）适配一次，防止空白。
                    self.fitCameraToModel(
                        model,
                        size: sceneView.bounds.size.width > 0
                            ? sceneView.bounds.size
                            : CGSize(width: 326, height: 218)
                    )
                } else {
                    self.fitCameraToModel(model)
                }
            }
        )
    }            

    /// 依据模型真实包围盒与固定视角，自动计算相机位置，保证车辆完整入镜且尽量铺满画面。
    private func fitCameraToModel(_ model: Entity, size: CGSize? = nil) {
        guard let camera = camera else { return }
        let viewSize = size ?? sceneView?.bounds.size ?? CGSize(width: 326, height: 218)
        let bounds = model.visualBounds(relativeTo: nil)
        let center = bounds.center
        let half = bounds.extents / 2

        // 用前后车门推断车头朝向，不依赖模型的坐标轴约定；失败时回退到最长水平轴。
        // （实测该模型：车头 = +Z，左前门在 +X，即车身左侧是 +X。）
        let longAxis = inferredLongitudinalAxis() ??
            (half.x >= half.z ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 0, 1))
        // 车身右侧 = 车头 × 上。相机放在右前方时，车头在画面里朝右，与参考图一致。
        let sideAxis = simd_normalize(simd_cross(longAxis, SIMD3<Float>(0, 1, 0)))
    
        // 参考图机位：离车头 42° （前脸与侧面投影比约 1:2.4，与参考图一致）、
        // 仰角 15° 的右前 3/4 视角。实测该角度下车辆横向占画面约 97%、纵向约 80%。
        let azimuth: Float = 42 * .pi / 180
        let elevation: Float = 15 * .pi / 180
        var direction = (longAxis * cos(azimuth) + sideAxis * sin(azimuth)) * cos(elevation)
        direction.y = sin(elevation)
        direction = simd_normalize(direction)

        // 相机基向量，用于把包围盒半尺寸投影到屏幕横/纵/景深方向。
        let forward = -direction
        let screenRight = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let screenUp = simd_normalize(simd_cross(screenRight, forward))

        func projectedHalfExtent(_ axis: SIMD3<Float>) -> Float {
            abs(axis.x) * half.x + abs(axis.y) * half.y + abs(axis.z) * half.z
        }
        let extentRight = projectedHalfExtent(screenRight)
        let extentUp = projectedHalfExtent(screenUp)
        let depthHalf = projectedHalfExtent(forward)

        let halfVerticalFOV = Float(camera.camera.fieldOfViewInDegrees) * .pi / 360
        let aspect = Float(max(viewSize.width, 1) / max(viewSize.height, 1))
        let halfHorizontalFOV = atan(tan(halfVerticalFOV) * aspect)

        // 让包围盒刚好落在视锥内的最小距离，再留 4% 边距 （兼顾开门动画不越界）。
        let distanceForWidth = depthHalf + extentRight / tan(halfHorizontalFOV)
        let distanceForHeight = depthHalf + extentUp / tan(halfVerticalFOV)
        let distance = max(distanceForWidth, distanceForHeight) * 1.04
        lastFitSize = viewSize

        let position = center + direction * distance
        camera.look(at: center, from: position, relativeTo: nil)
    }

    /// 前后车门包围盒中心的连线方向即为车头朝向。
    private func inferredLongitudinalAxis() -> SIMD3<Float>? {
        func groupCenter(_ doors: [CarDoor]) -> SIMD3<Float>? {
            let centers = doors.compactMap {
                doorEntities[$0]?.visualBounds(relativeTo: nil).center
            }
            guard centers.count == doors.count else { return nil }
            return centers.reduce(SIMD3<Float>.zero, +) / Float(centers.count)
        }
        guard let front = groupCenter([.frontLeft, .frontRight]),
              let rear = groupCenter([.rearLeft, .rearRight]),
              let model = loadedModel else { return nil }
        var axis = front - rear
        axis.y = 0
        let length = simd_length(axis)
        let half = model.visualBounds(relativeTo: nil).extents / 2
        // 前后门中心距离应明显大于车宽，否则视为节点数据不可靠，改用坐标轴回退。
        guard length > max(half.x, half.z) * 0.3 else { return nil }
        return axis / length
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
        let sceneView = CarARView(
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
        // 机位与距离都会在模型加载后按真实包围盒重新计算，这里只放一个占位。
        // 视场角偏窄，接近参考图的中长焦车辆摄影效果，透视畸变更小。
        camera.camera.fieldOfViewInDegrees = 32

        let cameraAnchor = AnchorEntity(world: .zero)
        cameraAnchor.addChild(camera)
        sceneView.scene.addAnchor(cameraAnchor)

        let doorController = controller
        sceneView.onLayout = { [weak doorController] size in
            doorController?.viewDidLayout(size)
        }
        controller.configureCamera(camera, anchor: cameraAnchor)
        controller.attach(to: sceneView)
        return sceneView
    }

    func updateUIView(_ uiView: ARView, context: Context) {}
}

/// 把每次布局后的真实画面尺寸上报给控制器，用于重新适配相机。
private final class CarARView: ARView {
    var onLayout: ((CGSize) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 0, bounds.height > 0 {
            onLayout?(bounds.size)
        }
    }
}
