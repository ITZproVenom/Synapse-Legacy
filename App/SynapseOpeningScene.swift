import SceneKit
import SwiftUI
import UIKit

/// Lit, procedural geometry rendered in perspective. No imported brand assets.
struct SynapseOpeningScene: UIViewRepresentable {
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        let scene = SCNScene()
        view.scene = scene
        view.backgroundColor = UIColor(red: 0.045, green: 0.030, blue: 0.105, alpha: 1)
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.isPlaying = true

        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 50
        camera.position = SCNVector3(0, 0, 12.0)
        scene.rootNode.addChildNode(camera)
        view.pointOfView = camera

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
        for index in 0..<8 {
            let hue = colors[index % colors.count]
            let box = SCNBox(width: 1.35, height: 0.82, length: 0.11, chamferRadius: 0.05)
            box.firstMaterial = material(hue, emissive: 0.08)
            let panel = SCNNode(geometry: box)
            let side: Float = index.isMultiple(of: 2) ? -1 : 1
            let row = Float(index / 2) - 1.5
            panel.position = SCNVector3(side * (8.5 + Float(index) * 0.33), row * 2.2, -1.4 + Float(index % 3))
            panel.eulerAngles = SCNVector3(0.42, side * 1.2, row * 0.28)
            for line in 0..<3 {
                let bar = SCNBox(width: CGFloat(0.74 - 0.16 * Double(line)), height: 0.04, length: 0.015, chamferRadius: 0.01)
                bar.firstMaterial = material(.white, emissive: 0.45)
                let stripe = SCNNode(geometry: bar)
                stripe.position = SCNVector3(-0.18, 0.2 - Float(line) * 0.13, 0.065)
                panel.addChildNode(stripe)
            }
            scene.rootNode.addChildNode(panel)
            let swing = SCNAction.group([
                .move(to: SCNVector3(-side * (1.0 + Float(index % 3) * 0.7), row * 0.72, 0.7), duration: 0.53),
                .rotateTo(x: 0.05, y: 0.14 * CGFloat(side), z: 0.18 * CGFloat(row), duration: 0.53, usesShortestUnitArc: true)
            ])
            swing.timingMode = .easeOut
            let converge = SCNAction.group([
                .move(to: SCNVector3(0, 0, -0.4), duration: 0.34), .scale(to: 0.06, duration: 0.34), .fadeOut(duration: 0.34)
            ])
            converge.timingMode = .easeInEaseOut
            panel.runAction(.sequence([.wait(duration: 0.04 + 0.052 * Double(index)), swing, converge]))
        }

        let sparkGeo = SCNSphere(radius: 0.075)
        sparkGeo.firstMaterial = material(colors[1], emissive: 0.75)
        let spark = SCNNode(geometry: sparkGeo)
        spark.position = SCNVector3(0, 0, 1.5)
        scene.rootNode.addChildNode(spark)
        spark.runAction(.sequence([.scale(to: 1.9, duration: 0.22), .scale(to: 0.72, duration: 0.25), .wait(duration: 0.28), .fadeOut(duration: 0.39)]))

        for i in 0..<16 {
            let sphere = SCNSphere(radius: i.isMultiple(of: 4) ? 0.052 : 0.027)
            sphere.firstMaterial = material(colors[i % 3], emissive: 0.5)
            let fragment = SCNNode(geometry: sphere)
            fragment.opacity = 0
            fragment.position = SCNVector3(0, 0, 0.8)
            scene.rootNode.addChildNode(fragment)
            let angle = Float(i) * .pi / 8
            let spread: Float = i.isMultiple(of: 2) ? 3.2 : 2.1
            fragment.runAction(.sequence([.wait(duration: 0.86 + Double(i % 4) * 0.028), .fadeIn(duration: 0.07),
                                          .group([.move(to: SCNVector3(cos(angle) * spread, sin(angle) * spread * 0.51, 0.2), duration: 0.40),
                                                  .fadeOut(duration: 0.40)])]))
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}

    static func dismantleUIView(_ view: SCNView, coordinator: ()) {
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
