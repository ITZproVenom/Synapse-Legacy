import SceneKit
import SwiftUI
import UIKit

/// Lit, procedural geometry rendered in perspective. No imported brand assets.
struct SynapseOpeningScene: UIViewRepresentable {
    /// The owner starts its handoff and sound only when the scene has prepared.
    let onPrepared: @MainActor (Bool) -> Bool

    @MainActor
    final class Coordinator {
        var finishPreparation: ((Bool) -> Void)?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        let scene = SCNScene()
        view.scene = scene
        view.backgroundColor = UIColor(red: 0.045, green: 0.030, blue: 0.105, alpha: 1)
        #if targetEnvironment(simulator)
        view.antialiasingMode = .none
        view.preferredFramesPerSecond = 30
        #else
        view.antialiasingMode = .multisampling2X
        view.preferredFramesPerSecond = 60
        #endif
        // Build a paused scene. The cold renderer must never consume the timeline.
        view.isPlaying = false
        var moves: [(SCNNode, SCNAction)] = []

        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 50
        camera.position = SCNVector3(0, 0, 10.6)
        scene.rootNode.addChildNode(camera)
        view.pointOfView = camera
        let cameraPull = SCNAction.move(to: SCNVector3(0, 0, 8.8), duration: 1.34)
        cameraPull.timingMode = .easeInEaseOut
        moves.append((camera, cameraPull))

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 420
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .omni
        key.light?.intensity = 850
        key.position = SCNVector3(-3, 4, 6)
        scene.rootNode.addChildNode(key)

        let colors: [UIColor] = [
            UIColor(red: 0.53, green: 0.26, blue: 0.98, alpha: 1),
            UIColor(red: 0.16, green: 0.82, blue: 0.98, alpha: 1),
            UIColor(red: 0.99, green: 0.32, blue: 0.70, alpha: 1)
        ]
        let panelGeometries = colors.map { hue in
            let box = SCNBox(width: 2.28, height: 1.27, length: 0.22, chamferRadius: 0.09)
            box.chamferSegmentCount = 2
            box.firstMaterial = material(hue, emissive: 0.16)
            return box
        }
        let stripeMaterial = material(.white, emissive: 0.45)
        let stripeGeometries = (0..<3).map { line in
            let bar = SCNBox(width: CGFloat(1.22 - 0.22 * Double(line)), height: 0.058, length: 0.02, chamferRadius: 0)
            bar.firstMaterial = stripeMaterial
            return bar
        }
        for index in 0..<8 {
            let panel = SCNNode(geometry: panelGeometries[index % colors.count])
            let side: Float = index.isMultiple(of: 2) ? -1 : 1
            let row = Float(index / 2) - 1.5
            panel.position = SCNVector3(side * (8.6 + Float(index) * 0.31), row * 2.2, -2.0 + Float(index % 3) * 0.75)
            panel.eulerAngles = SCNVector3(0.42, side * 1.2, row * 0.28)
            for (line, geometry) in stripeGeometries.enumerated() {
                let stripe = SCNNode(geometry: geometry)
                stripe.position = SCNVector3(-0.20, 0.28 - Float(line) * 0.18, 0.12)
                panel.addChildNode(stripe)
            }
            scene.rootNode.addChildNode(panel)
            // Front and rear cards cross at different depths, then fold into the central spark.
            let depth: Float = index % 4 < 2 ? 2.2 : -0.65
            let swing = SCNAction.group([
                .move(to: SCNVector3(side * (2.2 + abs(row) * 0.65), row * 0.8, depth), duration: 0.52),
                .rotateTo(x: 0.26, y: -0.60 * CGFloat(side), z: 0.20 * CGFloat(row), duration: 0.52, usesShortestUnitArc: true)
            ])
            swing.timingMode = .easeOut
            let cross = SCNAction.group([
                .move(to: SCNVector3(-side * (1.35 + abs(row) * 0.22), row * 0.65, depth * 0.55), duration: 0.43),
                .rotateTo(x: -0.15, y: 0.70 * CGFloat(side), z: -0.16 * CGFloat(row), duration: 0.43, usesShortestUnitArc: true)
            ])
            cross.timingMode = .easeInEaseOut
            let converge = SCNAction.group([
                .move(to: SCNVector3(0, 0, 0.4), duration: 0.33),
                .scale(to: 0.03, duration: 0.33),
                .rotateBy(x: 0.46, y: 1.2 * CGFloat(side), z: 0.22, duration: 0.33),
                .sequence([.wait(duration: 0.16), .fadeOut(duration: 0.17)])
            ])
            converge.timingMode = .easeInEaseOut
            moves.append((panel, .sequence([.wait(duration: 0.12 + 0.040 * Double(index)), swing, cross, converge])))
        }

        let sparkGeo = SCNSphere(radius: 0.13)
        sparkGeo.segmentCount = 14
        sparkGeo.firstMaterial = material(colors[1], emissive: 0.75)
        let spark = SCNNode(geometry: sparkGeo)
        spark.position = SCNVector3(0, 0, 1.5)
        scene.rootNode.addChildNode(spark)
        moves.append((spark, .sequence([.scale(to: 1.9, duration: 0.22), .scale(to: 0.72, duration: 0.25), .wait(duration: 0.65), .scale(to: 2.4, duration: 0.15), .fadeOut(duration: 0.39)])))

        for i in 0..<16 {
            let sphere = SCNSphere(radius: i.isMultiple(of: 4) ? 0.068 : 0.038)
            sphere.segmentCount = 8
            sphere.firstMaterial = material(colors[i % 3], emissive: 0.5)
            let fragment = SCNNode(geometry: sphere)
            fragment.opacity = 0
            fragment.position = SCNVector3(0, 0, 0.8)
            scene.rootNode.addChildNode(fragment)
            let angle = Float(i) * .pi / 8
            let spread: Float = i.isMultiple(of: 2) ? 3.9 : 2.4
            moves.append((fragment, .sequence([.wait(duration: 1.19 + Double(i % 4) * 0.028), .fadeIn(duration: 0.07),
                                          .group([.move(to: SCNVector3(cos(angle) * spread, sin(angle) * spread * 0.51, 0.2), duration: 0.40),
                                                  .fadeOut(duration: 0.40)])])))
        }

        let coordinator = context.coordinator
        coordinator.finishPreparation = { [weak view] prepared in
            guard let view, view.scene != nil, onPrepared(prepared) else { return }
            for (node, action) in moves { node.runAction(action) }
            view.isPlaying = true
        }
        view.prepare([scene], completionHandler: { [weak coordinator] prepared in
            Task { @MainActor in
                let finish = coordinator?.finishPreparation
                coordinator?.finishPreparation = nil
                finish?(prepared)
            }
        })
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        coordinator.finishPreparation = nil
        view.isPlaying = false
        view.scene = nil
    }

    private func material(_ color: UIColor, emissive: CGFloat) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color
        material.emission.contents = color.withAlphaComponent(emissive)
        material.roughness.contents = 0.34
        material.metalness.contents = 0.21
        return material
    }
}
