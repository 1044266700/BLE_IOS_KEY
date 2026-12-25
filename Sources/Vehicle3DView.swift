import Combine
import RealityKit
import SwiftUI
import UIKit
import simd

// MARK: - 车灯节点
enum CarLight: String, CaseIterable, Hashable {
    case lowBeamLeft, lowBeamRight
    case highBeamLeft, highBeamRight
    case drlLeft, drlRight
    case brakeLeft, brakeRight, brakeHigh
    case tailLeft, tailRight
    
    /// USD 模型中的实际节点名（去掉路径前缀，RealityKit 用 findEntity(named:) 查找）
    var nodeName: String {
        switch self {
        case .lowBeamLeft:   return "w206_headlight_L_001_w206_lowbeam_0"
        case .lowBeamRight:  return "w206_headlight_R_001_w206_lowbeam_0"
        case .highBeamLeft:  return "w206_headlight_L_001_w206_highbeam_0"
        case .highBeamRight: return "w206_headlight_R_001_w206_highbeam_0"
        case .drlLeft:       return "w206_headlight_L_001_w206_drl_L_0"
        case .drlRight:      return "w206_headlight_R_001_w206_drl_R_0"
        case .brakeLeft:     return "w206_taillight_euro_L_w206_shader_brake_0_0"
        case .brakeRight:    return "w206_taillight_euro_R_w206_shader_brake_0_0"
        case .brakeHigh:     return "w206_chmsl_sedan_w206_shader_brake_0_0"
        case .tailLeft:      return "w206_tailgatelight_L_w206_lights_global_0"
        case .tailRight:     return "w206_tailgatelight_R_w206_lights_global_0"
        }
    }
    
    /// 点亮时的自发光颜色
    var emissiveColor: UIColor {
        switch self {
        case .lowBeamLeft, .lowBeamRight,
             .highBeamLeft, .highBeamRight,
             .drlLeft, .drlRight:
            return UIColor(red: 1.0, green: 0.97, blue: 0.88, alpha: 1) // 暖白大灯
        case .brakeLeft, .brakeRight, .brakeHigh:
            return UIColor(red: 1.0, green: 0.08, blue: 0.05, alpha: 1) // 红色刹车
        case .tailLeft, .tailRight:
            return UIColor(red: 0.85, green: 0.06, blue: 0.06, alpha: 1) // 暗红尾灯
        }
    }
    
    var emissiveIntensity: Float {
        switch self {
        case .lowBeamLeft, .lowBeamRight,
             .highBeamLeft, .highBeamRight: return 4.0
        case .drlLeft, .drlRight:           return 2.5
        case .brakeLeft, .brakeRight, .brakeHigh: return 3.0
        case .tailLeft, .tailRight:         return 1.5
        }
    }
    
    static var frontLights: [CarLight] {
        [.lowBeamLeft, .lowBeamRight, .drlLeft, .drlRight]
    }
    
    static var rearLights: [CarLight] {
        [.brakeLeft, .brakeRight, .brakeHigh, .tailLeft, .tailRight]
    }
    
    static var all: [CarLight] { frontLights + rearLights }
}

// MARK: - 后视镜转向灯 (双闪用)
enum CarFlasher: String, CaseIterable {
    case left, right
    
    var nodeName: String {
        switch self {
        case .left: return "w206_mirror_L_w206_leftflash_0"
        case .right: return "w206_mirror_R_w206_rightflash_0"
        }
    }
}
// MARK: - 车门节点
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
    private var lightEntities: [CarLight: Entity] = [:]
    private var lightOriginalMaterials: [CarLight: [RealityKit.Material]] = [:]
    private var lightOffMaterials: [CarLight: [RealityKit.Material]] = [:]
    private var lightOnMaterials: [CarLight: [RealityKit.Material]] = [:]
    private var lightBlinkWorkItems: [DispatchWorkItem] = []
    @Published private(set) var lightsOn = false

    private var flasherEntities: [CarFlasher: Entity] = [:]
    private var flasherOnMaterials: [CarFlasher: [RealityKit.Material]] = [:]
    private var flasherOffMaterials: [CarFlasher: [RealityKit.Material]] = [:]
    private var loadCancellable: AnyCancellable?
    private var isLoading = false
    private var lastFitSize: CGSize = .zero
    // 相机拟合结果，用于开门时动态后拉、关门时推回。
    private var cameraDirection: SIMD3<Float>?
    private var cameraLookPoint: SIMD3<Float>?
    private var baseCameraDistance: Float = 0
    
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
        updateCameraPullback(animated: true)
    }

    func setAll(open: Bool, animated: Bool) {
        guard isLoaded else { return }
        for door in CarDoor.allCases where openDoors.contains(door) != open {
            animate(door, open: open, animated: animated)
        }
        openDoors = open ? Set(CarDoor.allCases) : []
        updateCameraPullback(animated: animated)
    }

    /// 开门后车身横向约变为 1.8 倍，按几何拟合结果相机需后拉约 1.24 倍才能装下四门。
    private func updateCameraPullback(animated: Bool) {
        guard let camera = camera,
              let direction = cameraDirection,
              let lookPoint = cameraLookPoint,
              baseCameraDistance > 0 else { return }
        let anyOpen = !openDoors.isEmpty
        let targetDistance = baseCameraDistance * (anyOpen ? 1.24 : 1.0)
        let position = lookPoint + direction * targetDistance
        if animated {
            var target = camera.transform
            target.translation = position
            camera.move(to: target, relativeTo: nil, duration: 0.6, timingFunction: .easeInOut)
        } else {
            camera.look(at: lookPoint, from: position, relativeTo: nil)
        }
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

                // 收集车灯节点，预先生成"亮/灭"两套材质，运行时只做切换。
                self.prepareLights(in: model)
                self.prepareFlashers(in: model)
                self.prepareExteriorMaterials(in: model)
                           
                let anchor = AnchorEntity(world: .zero)
                self.addGroundShadow(to: anchor, model: model)
                anchor.addChild(model)
                           
                // 主光与相机同侧（车身右前），照亮镜头可见的车身侧面与前脸。
                let keyLight = DirectionalLight()
                keyLight.light.intensity = 700
                keyLight.components.set(DirectionalLightComponent.Shadow())
                keyLight.position = [-2.5, 4.0, 3.0]
                keyLight.look(at: [0, 0.6, 0], from: keyLight.position, relativeTo: nil)
                anchor.addChild(keyLight)

                // 对侧补光，避免车身暗部完全死黑，保留车身线条。
                let fillLight = DirectionalLight()
                fillLight.light.intensity = 450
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

    /// 直接调整 App 加载的 USDZ 材质，避免 Blender 修改只停留在预览图。
    private func prepareExteriorMaterials(in model: Entity) {
        func update(_ entity: Entity) {
            if let modelEntity = entity as? ModelEntity,
                  var materials = modelEntity.model?.materials {
                // USDZ 中每种材质都有独立节点，节点名包含材质标识。
                // 不读取 iOS 18+ 的 Material.name，确保 iOS 16.6.1 同样生效。
                let nodeName = modelEntity.parent?.name.lowercased() ?? modelEntity.name.lowercased()
                let identifiers = [
                    "w206_glass_int", "w206_glass", "w206_paint",
                    "w206_chrome", "w206_trim", "w206_color1", "w206_color2",
                    "w206_plast_rgb", "w206_gray_glossy"
                ]
                let matchedMaterialName = identifiers.first(where: {
                    nodeName.hasSuffix("_\($0)_0")
                })

            for index in materials.indices {
                guard var material = materials[index] as? PhysicallyBasedMaterial,
                      let name = matchedMaterialName else { continue }

                switch name {
                case "w206_paint":
                    material.baseColor = .init(
                        tint: UIColor(red: 0.72, green: 0.75, blue: 0.78, alpha: 1.0),
                        texture: nil
                    )
                    material.metallic = .init(floatLiteral: 0.18)
                    material.roughness = .init(floatLiteral: 0.32)
                    material.clearcoat = .init(floatLiteral: 0.22)
                    material.clearcoatRoughness = .init(floatLiteral: 0.32)
                case "w206_glass" :
                    material.baseColor = .init(
                        tint: UIColor(red: 0.30, green: 0.34, blue: 0.38, alpha: 1.0),
                        texture: nil
                    )
                    material.metallic = .init(floatLiteral: 0.0)
                    material.roughness = .init(floatLiteral: 0.12)
                    material.blending = .transparent(opacity: .init(floatLiteral: 0.22))
                case "w206_glass_int":
                    material.baseColor = .init(tint: .darkGray, texture: nil)
                    material.roughness = .init(floatLiteral: 0.12)
                    material.blending = .transparent(opacity: .init(floatLiteral: 0.10))
                case "w206_chrome", "w206_trim":
                    material.baseColor = .init(
                        tint: UIColor(red: 0.55, green: 0.58, blue: 0.62, alpha: 1.0),
                        texture: nil
                    )
                    material.metallic = .init(floatLiteral: 0.95)
                    material.roughness = .init(floatLiteral: 0.20)
                case "w206_color1":
                    material.baseColor = .init(
                        tint: UIColor(red: 0.055, green: 0.065, blue: 0.075, alpha: 1.0),
                        texture: nil
                    )
                    material.metallic = .init(floatLiteral: 0.55)
                    material.roughness = .init(floatLiteral: 0.32)
                case "w206_color2", "w206_plast_rgb":
                    material.baseColor = .init(
                        tint: UIColor(red: 0.012, green: 0.015, blue: 0.018, alpha: 1.0),
                        texture: nil
                    )
                    material.metallic = .init(floatLiteral: 0.10)
                    material.roughness = .init(floatLiteral: 0.48)
                case "w206_gray_glossy":
                    material.baseColor = .init(
                        tint: UIColor(red: 0.12, green: 0.13, blue: 0.14, alpha: 1.0),
                        texture: nil
                    )
                    material.metallic = .init(floatLiteral: 0.72)
                    material.roughness = .init(floatLiteral: 0.28)
                default:
                    continue
                }
                materials[index] = material
            }
            modelEntity.model?.materials = materials
        }
            for child in entity.children {
                update(child)
            }
        }
        
        update(model)
    }

    /// Blender 按当前车模烘焙的透明软阴影，轮廓与车轮、底盘位置一致。
    private func addGroundShadow(to anchor: AnchorEntity, model: Entity) {
        guard let image = UIImage(named: "CarBakedShadow")?.cgImage,
              let texture = try? TextureResource.generate(
                  from: image,
                  options: .init(semantic: .color)
              ) else { return }

        let bounds = model.visualBounds(relativeTo: nil)
        let size = bounds.extents
        // 烘焙相机的覆盖范围为 4.681 × 6.4，按模型实际尺寸等比例换算。
        let shadow = ModelEntity(
            mesh: .generatePlane(width: size.x * 2.34057, depth: size.z * 1.34568)
        )
        shadow.name = "BakedGroundShadow"
        shadow.position = [
            bounds.center.x,
            bounds.center.y - size.y / 2 + 0.003,
            bounds.center.z
        ]

        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))
        material.blending = .transparent(opacity: 1.0)
        shadow.model?.materials = [material]
        anchor.addChild(shadow)
    }

    private func prepareLights(in model: Entity) {
        for light in CarLight.all {
            guard let node = model.findEntity(named: light.nodeName) else { continue }
            // USD 里 Mesh 挂在 Xform 的子级 geometry 上，加载到 RealityKit 后同名
            let target = (node.findEntity(named: "geometry") as? ModelEntity)
                ?? (node as? ModelEntity)
            guard let modelEntity = target,
                  let original = modelEntity.model?.materials else { continue }

            lightEntities[light] = modelEntity
            lightOriginalMaterials[light] = original

            var offMats: [RealityKit.Material] = []
            var onMats: [RealityKit.Material] = []
            for mat in original {
                if var pbr = mat as? PhysicallyBasedMaterial {
                    var offPbr = pbr
                    offPbr.emissiveColor = .init(color: .black)
                    offMats.append(offPbr)

                    pbr.emissiveColor = .init(color: light.emissiveColor)
                    pbr.emissiveIntensity = light.emissiveIntensity
                    onMats.append(pbr)
                } else {
                    offMats.append(UnlitMaterial(color: .darkGray))
                    onMats.append(UnlitMaterial(color: light.emissiveColor))
                }
            }
            lightOffMaterials[light] = offMats
            lightOnMaterials[light] = onMats
            // 默认全部熄灭
            modelEntity.model?.materials = offMats
        }
        
        #if DEBUG
        print("[Car3D] lights found: \(lightEntities.keys.map { $0.rawValue }.sorted().joined(separator: ","))")
        #endif
    }

    /// 切换所有车灯的亮灭状态
    func setLights(on: Bool, animated: Bool = true) {
        guard isLoaded else { return }
        cancelBlink()
        lightsOn = on
        applyLights(on: on, animated: animated)
    }

    /// 短促地闪两次（闭锁反馈用）：大灯 + 后视镜转向灯一起双闪
    func flashLights() {
        guard isLoaded else { return }
        lightsOn = false
        applyLights(on: false, animated: false)
        flashHazardLights()
    }

    private func cancelBlink() {
        for w in lightBlinkWorkItems { w.cancel() }
        lightBlinkWorkItems.removeAll()
    }

    private func applyLights(on: Bool, animated: Bool) {
        for light in CarLight.all {
            guard let entity = lightEntities[light] as? ModelEntity,
                  let mats = on ? lightOnMaterials[light] : lightOffMaterials[light] else { continue }
            entity.model?.materials = mats
        }
    }

    // MARK: - 后视镜转向灯

    /// 给左右后视镜上的转向灯装上“亮/灭”材质
    private func prepareFlashers(in model: Entity) {
        for flasher in CarFlasher.allCases {
            guard let node = model.findEntity(named: flasher.nodeName) else { continue }
            let target = (node.findEntity(named: "geometry") as? ModelEntity)
                ?? (node as? ModelEntity)
            guard let modelEntity = target,
                  let original = modelEntity.model?.materials else { continue }
            flasherEntities[flasher] = modelEntity

            var off: [RealityKit.Material] = []
            var on: [RealityKit.Material] = []
            for mat in original {
                if var pbr = mat as? PhysicallyBasedMaterial {
                    var offPbr = pbr
                    offPbr.emissiveColor = .init(color: .black)
                    off.append(offPbr)

                    pbr.emissiveColor = .init(color: UIColor(red: 1.0, green: 0.55, blue: 0.10, alpha: 1)) // 琥珀色转向灯
                    pbr.emissiveIntensity = 5.0
                    on.append(pbr)
                } else {
                    off.append(UnlitMaterial(color: .darkGray))
                    on.append(UnlitMaterial(color: UIColor(red: 1.0, green: 0.55, blue: 0.10, alpha: 1)))
                }
            }
            flasherOnMaterials[flasher] = on
            flasherOffMaterials[flasher] = off
            modelEntity.model?.materials = off
        }
    }

    private func applyFlashers(on: Bool) {
        for flasher in CarFlasher.allCases {
            guard let e = flasherEntities[flasher]as? ModelEntity,
                  let mats = on ? flasherOnMaterials[flasher] : flasherOffMaterials[flasher] else { continue }
            e.model?.materials = mats
        }
    }

    /// 双闪时大灯 + 转向灯一起闪
    private func flashHazardLights() {
        cancelBlink()
        // 时序：亮 0.18s -> 灭 0.18s -> 亮 0.18s -> 灭
        let seq: [(Double, Bool)] = [(0, true), (0.18, false), (0.38, true), (0.58, false)]
        for (delay, on) in seq {
            let work = DispatchWorkItem { [weak self] in
                self?.applyFlashers(on: on)
                self?.applyRearHazards(on: on)
            }
            lightBlinkWorkItems.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    /// 后方红色警示灯（与琥珀色后视镜灯一起闪，形成"全车双闪"效果）
    private func applyRearHazards(on: Bool) {
        for light in [CarLight.brakeLeft, .brakeRight, .brakeHigh] {
            guard let entity = lightEntities[light] as? ModelEntity,
                  let mats = on ? lightOnMaterials[light] : lightOffMaterials[light] else { continue }
            entity.model?.materials = mats
        }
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
    
        // 参考图机位：离车头 42°（能同时看到前脸与侧面）、仰角 15° 的右前 3/4 视角。
        let azimuth: Float = 42 * .pi / 180
        let elevation: Float = 15 * .pi / 180
        var direction = (longAxis * cos(azimuth) + sideAxis * sin(azimuth)) * cos(elevation)
        direction.y = sin(elevation)
        direction = simd_normalize(direction)

        // 相机基向量，用于把包围盒角点投影到屏幕横/纵/景深方向。
        let forward = -direction
        let screenRight = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let screenUp = simd_normalize(simd_cross(screenRight, forward))

        let halfVerticalFOV = Float(camera.camera.fieldOfViewInDegrees) * .pi / 360
        let aspect = Float(max(viewSize.width, 1) / max(viewSize.height, 1))
        let tanV = tan(halfVerticalFOV)
        let tanH = tanV * aspect
        guard aspect > 0, tanV > 0, tanH > 0 else { return }
    
        // 包围盒 8 个角点（相对中心）。
        var corners: [SIMD3<Float>] = []
        for sx: Float in [-1, 1] {
            for sy: Float in [-1, 1] {
                for sz: Float in [-1, 1] {
                    corners.append(center + half * SIMD3<Float>(sx, sy, sz))
                }
            }
        }
    
        // 透视投影下近端角点会偏大、远端偏小，单纯按单点算距离会让车偏小、偏一侧。
        // 这里迭代求“相机距离 + 注视点”：让 8 个角点在画面中的投影跨度铺满 fill，
        // 并把投影中心对正画面中心。0.97 表示车身宽度约占画面 97%，近乎贴边。
        let fill: Float = 0.97
        var lookPoint = center
        var distance: Float = max(bounds.extents.z, 1)
        for _ in 0..<8 {
            var minX = Float.greatestFiniteMagnitude, maxX = -Float.greatestFiniteMagnitude
            var minY = Float.greatestFiniteMagnitude, maxY = -Float.greatestFiniteMagnitude
            for corner in corners {
                let rel = corner - lookPoint
                let depth = distance + simd_dot(rel, forward)
                guard depth > 0.001 else { continue }
                let px = simd_dot(rel, screenRight) / (depth * tanH)
                let py = simd_dot(rel, screenUp) / (depth * tanV)
                minX = min(minX, px); maxX = max(maxX, px)
                minY = min(minY, py); maxY = max(maxY, py)
            }
            guard minX.isFinite, maxX.isFinite, minY.isFinite, maxY.isFinite else { break }
            let centerX = (minX + maxX) / 2
            let centerY = (minY + maxY) / 2
            let span = max(maxX - minX, maxY - minY)
            guard span > 0 else { break }
            // 投影跨度与距离近似成反比，按 span/(2*fill) 缩放距离。
            let newDistance = distance * span / (2 * fill)
            distance = max(newDistance, 0.1)
            // 把投影中心偏移量换算回世界空间，移动注视点使其回到画面中心。
            lookPoint += screenRight * (centerX * distance * tanH)
                       + screenUp * (centerY * distance * tanV)
        }
        lastFitSize = viewSize

        let position = lookPoint + direction * distance
        camera.look(at: lookPoint, from: position, relativeTo: nil)

        // 记录基础机位，供开门时动态后拉使用。
        cameraDirection = direction
        cameraLookPoint = lookPoint
        baseCameraDistance = distance
        updateCameraPullback(animated: false)

        #if DEBUG
        print("[Car3D] fit view=\(Int(viewSize.width))x\(Int(viewSize.height)) " +
              "bounds=\(bounds.extents) distance=\(distance) look=\(lookPoint)")
        #endif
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
        // 降低环境曝光，避免黑色车漆、玻璃和镀铬区域高光过曝。
        sceneView.environment.lighting.intensityExponent = -0.4

        let camera = PerspectiveCamera()
        // 机位与距离都会在模型加载后按真实包围盒重新计算，这里只放一个占位。
        // 视场角偏窄，接近参考图的中长焦车辆摄影效果，透视畸变更小。
        camera.camera.fieldOfViewInDegrees = 32
        // 显式指定按垂直方向计算 FOV（该 API 仅 iOS 18+ 可用；默认也是垂直，低版本不受影响）。
        if #available(iOS 18.0, *) {
            camera.camera.fieldOfViewOrientation = .vertical
        }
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
