import RealityKit
import UIKit

extension Critter {
    var tint: UIColor {
        switch self {
        case .moss: UIColor(red: 0.42, green: 0.81, blue: 0.38, alpha: 1)
        case .ember: UIColor(red: 1, green: 0.55, blue: 0.30, alpha: 1)
        case .drop: UIColor(red: 0.28, green: 0.72, blue: 0.96, alpha: 1)
        case .flint: UIColor(red: 0.72, green: 0.57, blue: 0.92, alpha: 1)
        }
    }

    var accent: UIColor {
        switch self {
        case .moss: UIColor(red: 0.88, green: 0.94, blue: 0.44, alpha: 1)
        case .ember: UIColor(red: 1, green: 0.82, blue: 0.39, alpha: 1)
        case .drop: UIColor(red: 0.64, green: 0.94, blue: 0.95, alpha: 1)
        case .flint: UIColor(red: 0.91, green: 0.77, blue: 0.97, alpha: 1)
        }
    }

    var shade: UIColor {
        switch self {
        case .moss: UIColor(red: 0.06, green: 0.38, blue: 0.23, alpha: 1)
        case .ember: UIColor(red: 0.74, green: 0.14, blue: 0.10, alpha: 1)
        case .drop: UIColor(red: 0.07, green: 0.29, blue: 0.64, alpha: 1)
        case .flint: UIColor(red: 0.28, green: 0.18, blue: 0.45, alpha: 1)
        }
    }
}

typealias Point3 = SIMD3<Float>

@MainActor
final class FighterRig {
    let root = ModelEntity()
    let pivot = Entity(), chest = Entity(), head = Entity()
    let marker = Entity(), flash = Entity()
    private static let sphere = MeshResource.generateSphere(radius: 0.5)
    private static let block = MeshResource.generateBox(size: 1, cornerRadius: 0.22)
    private let tail = Entity()
    private static let petal = taperedMesh(sides: 8, waist: 0.37, sweep: 0.36)
    private static let crystal = taperedMesh(sides: 5, waist: 0.69, sweep: 0.04)

    // Flat normals keep the edges of the leaves, fins and crystals visible in AR.
    private static func taperedMesh(sides: Int, waist: Float, sweep: Float) -> MeshResource {
        var points: [Point3] = []
        var normals: [Point3] = []
        func triangle(_ a: Point3, _ b: Point3, _ c: Point3) {
            let normal = simd_normalize(simd_cross(b-a, c-a))
            points.append(contentsOf: [a,b,c])
            normals.append(contentsOf: [normal,normal,normal])
        }
        func ring(_ index: Int, _ y: Float, _ radius: Float) -> Point3 {
            let angle = Float(index % sides) * 2 * .pi / Float(sides)
            return [radius*cos(angle), y, radius*sin(angle) - sweep*y*y]
        }
        for i in 0..<sides {
            let a = ring(i, 0, 0.24), b = ring(i+1, 0, 0.24)
            let c = ring(i, waist, 0.5), d = ring(i+1, waist, 0.5)
            triangle(.zero,a,b)
            triangle(a,c,b)
            triangle(b,c,d)
            triangle(c,[0,1,-sweep],d)
        }
        var mesh = MeshDescriptor()
        mesh.positions = MeshBuffers.Positions(points)
        mesh.normals = MeshBuffers.Normals(normals)
        mesh.primitives = .triangles(points.indices.map { UInt32($0) })
        return (try? MeshResource.generate(from: [mesh])) ?? sphere
    }

    private func blade(_ parent: Entity, _ position: Point3, _ size: Point3,
                       _ color: UIColor, _ tilt: Float, pitch: Float = 0) {
        let mesh = kind == .flint ? Self.crystal : Self.petal
        let piece = ModelEntity(mesh: mesh, materials: [
            SimpleMaterial(color: color, roughness: 0.41, isMetallic: kind == .flint)
        ])
        piece.position = position
        piece.scale = size
        piece.orientation = simd_quatf(angle: tilt, axis: [0,0,1])
            * simd_quatf(angle: pitch, axis: [1,0,0])
        parent.addChild(piece)
    }

    private let ink = UIColor(red: 0.065, green: 0.08, blue: 0.16, alpha: 1)
    private let kind: Critter
    private var limbs: [Limb] = []
    static let unit: Float = 0.007

    private struct Limb {
        let upper: Entity, lower: Entity, tip: Entity
        @MainActor func bend(_ start: Point3, _ joint: Point3, _ end: Point3) {
            for (bone, a, b) in [(upper,start,joint), (lower,joint,end)] {
                bone.position = (a+b)*0.5
                bone.scale.y = simd_distance(a,b)+1.4
                bone.orientation = simd_quatf(from: [0,1,0], to: simd_normalize(b-a))
            }
            tip.position = end
        }
    }

    @discardableResult
    private func part(_ parent: Entity, _ p: Point3, _ size: Point3, _ color: UIColor,
                      square: Bool = false, tilt: Float = 0, glow: Bool = false) -> ModelEntity {
        let material: any Material
        if glow { material = UnlitMaterial(color: color) }
        else { material = SimpleMaterial(color: color, roughness: 0.54, isMetallic: false) }
        let piece = ModelEntity(mesh: square ? Self.block : Self.sphere, materials: [material])
        piece.scale = size
        piece.position = p
        piece.orientation = simd_quatf(angle: tilt, axis: [0,0,1])
        parent.addChild(piece)
        return piece
    }

    init(_ fighter: ArenaCombat.Fighter) {
        kind = fighter.kind
        let color = kind.tint, trim = kind.accent
        let stone = kind == .flint
        root.name = "fighter-\(fighter.id)"
        root.collision = CollisionComponent(shapes: [.generateBox(size: [0.17,0.22,0.15]).offsetBy(translation: [0,0.105,0])])
        let model = Entity()
        model.scale = Point3(repeating: Self.unit)
        root.addChild(model)
        model.addChild(pivot)
        model.addChild(marker)
        model.addChild(flash)
        pivot.addChild(chest)
        chest.addChild(head)
        chest.addChild(tail)
        tail.position = [0,2,-3]
        let shade = kind.shade
        switch kind {
        case .moss:
            part(chest,[0,4,-3],[13,13,7],shade)
            part(chest,[0,4,-5],[10,10,5],color)
            blade(head,[0,6,-1],[4,5,2],shade,0,pitch:-0.6)
            part(head,[0,5,3.8],[2,2,1.5],trim,square:true,tilt:.pi/4)
        case .ember:
            part(tail,[0,1,-4],[4,4,10],shade)
            blade(tail,[0,1,-7],[6,10,5],color,0,pitch:-0.9)
            blade(tail,[0,2,-8],[4,8,4],trim,0,pitch:-0.65)
            blade(head,[0,5,1],[4,7,4],shade,0,pitch:-0.35)
        case .drop:
            part(tail,[0,0,-4],[3.5,3.5,10],shade)
            blade(head,[0,5,0],[4,7,4],trim,0,pitch:-0.7)
            part(head,[0,5,4.7],[2,2.4,1],.white)
        case .flint:
            part(chest,[0,4,-4],[13,12,5],shade,square:true)
            part(head,[0,5.6,6],[3,3,1],trim,square:true,tilt:.pi/4,glow:true)
            part(head,[0,0,5.4],[10,3.4,2],shade,square:true)
        }
        head.position = [0,10,0.6]
        part(chest,[0,4,0],[11,12,8],color,square:stone)
        part(chest,[0,4,3],[7,8,2.8],trim)
        part(chest,[0,1,0],[11.3,2,8.5],ink)
        part(chest,[0,1,4.2],[2,2,0.7],trim,square:true,tilt:.pi/4)
        part(chest,[0,7,0],[12,3,10],ink)
        part(chest,[0,7,4.8],[5,1.1,0.6],trim,square:true)
        part(head,[0,2,0],[15,11,12],color,square:stone)
        part(head,[0,0,5],[6,3,2],trim)
        part(head,[0,0.3,6],[1.5,0.9,0.5],ink)
        for s: Float in [-1,1] {
            part(head,[s*3,2.5,5.3],[3.3,4,1.4],ink)
            part(head,[s*3,2.1,5.91],[1.8,2,0.5],trim)
            part(head,[s*3-0.4,3.2,5.98],[0.9,0.9,0.4],.white)
            part(head,[s*3,4.3,5.4],[4.4,1,1],ink,square:true,tilt:s*0.34)
            switch kind {
            case .moss:
                blade(head,[s*2,5,0],[5.3,9,2.8],color,-s*0.68)
                blade(head,[s*2,5,1],[2,7.8,1.4],trim,-s*0.68)
                blade(chest,[s*3,7,0],[5,7,4],shade,-s*1.9)
                blade(chest,[s*2,7,3],[3,5,2],trim,-s*2.35)
                blade(chest,[s*2,6,-5],[5,7,3],trim,-s*0.68)
            case .ember:
                blade(head,[s*4,4,0],[5.5,8,5],shade,-s*0.38)
                blade(head,[s*4,4,1.4],[3.5,6,3],trim,-s*0.38)
                blade(head,[s*4,1,3],[4,6,3],trim,-s*1.7)
                part(head,[s*5,1,4],[3.8,1,1],shade,tilt:s*0.35)
                blade(chest,[s*3,6,-3],[4,5,4],shade,-s*0.65,pitch:-0.7)
            case .drop:
                blade(tail,[0,0,-8],[4,6,2],trim,-s*1.15,pitch:-0.7)
                blade(head,[s*5,1,0],[5,7,2],shade,-s*0.86)
                blade(head,[s*5,1,1],[3,6.6,1.5],trim,-s*1.3)
                blade(chest,[s*3,6,-2],[4,7,3],shade,-s*0.5,pitch:-1)
                part(head,[s*5.2,0.6,4],[1.5,1.5,1.5],.white)
            case .flint:
                blade(head,[s*4,6,0],[5,6,5],trim,-s*0.42)
                blade(head,[s*6,5,-2],[4,5,4],shade,-s*0.94)
                part(chest,[s*6,6,0],[6,5,7],shade,square:true,tilt:-s*0.35)
                blade(chest,[s*6,7,0],[5,5,5],color,-s*0.95)
                blade(chest,[s*3,6,-5],[5,6,5],trim,-s*0.25)
            }
            for arm in [true,false] {
                let base = arm ? chest : pivot
                let upper = part(base,.zero,[3.5,1,3.5],ink)
                let lower = part(base,.zero,[4,1,4],color,square:stone)
                let tip = Entity()
                base.addChild(tip)
                if arm {
                    if stone { tip.scale = Point3(repeating:1.18) }
                    for knuckle: Float in [-1,0,1] {
                        part(tip,[knuckle*1.4,0.5,2.4],[1.5,2.6,1.5],shade,square:stone)
                    }
                    part(tip,[s*2.7,0,0],[0.8,2.6,2.6],trim,square:true,tilt:0)
                    part(tip,.zero,[5.8,5.5,6],color,square:stone)
                    part(tip,[-s*2,0,1],[2.5,3.2,3],trim)
                    part(tip,[0,0,-2],[5.6,5.4,1.7],ink,square:true)
                    part(tip,[0,0,-1.4],[5.7,5.5,0.6],trim,square:true)
                } else {
                    part(tip,[0,0,1],[5,4,7],color,square:true)
                    part(tip,[0,-1.6,1],[5.2,1,7.2],ink,square:true)
                    part(tip,[0,0,3.6],[4.9,2.2,2],trim,square:true)
                }
                limbs.append(Limb(upper:upper,lower:lower,tip:tip))
            }
        }
        let team: UIColor = fighter.team == .player ? .systemTeal : .systemOrange
        part(model,[0,0.18,0],[19,0.32,19],team,glow:true)
        part(marker,[0,0.1,0],[22,0.15,22],.white,glow:true)
        for i in 0..<8 {
            let a = Float(i) * .pi / 4
            part(flash, [sin(a)*5,cos(a)*5,0], [1,i%2 == 0 ? 6 : 3,1],
                 i%2 == 0 ? .white : .systemYellow, tilt:-a, glow:true)
        }
        flash.isEnabled = false
        pose(time:0)
    }

    func pose(time: Float, move: Technique? = nil, attack t: Float = 0,
              hit h: Float = 0, defeated: Bool = false, guardPose: Float = 0) {
        let spin = move == .spin
        let flying = move == .flying
        let load = smooth(0,0.15,t) - smooth(0.15,0.37,t)
        let strike = smooth(0.39,0.54,t) - smooth(0.58,0.74,t)
        let jab = move == .combo ? smooth(0.21,0.34,t) - smooth(0.36,0.47,t) : 0
        let windup = smooth(0.12,0.36,t) - smooth(0.36,0.54,t)
        let chamber = smooth(0.18,0.36,t) - smooth(0.62,0.79,t)
        let firstHit = move == .combo ? smooth(0.34,0.38,h) - smooth(0.39,0.50,h) : 0
        let recoil = smooth(0.54,0.63,h) - smooth(0.65,0.89,h) + firstHit*0.42
        let fall = defeated ? smooth(0.60,0.89,h) : 0
        let stride = sin(t * .pi * 10) * (smooth(0.08,0.17,t)-smooth(0.30,0.40,t)
            + smooth(0.70,0.79,t)-smooth(0.91,1,t))
        let breath = sin(time*4)
        let leap = max(0, 1 - pow((t-0.49)/0.28, 2))
        let turn = smooth(0.14,0.54,t)*0.75 + smooth(0.56,0.81,t)*0.25
        let hip: Float = 8.6 + breath*0.26 - load*1.6 - recoil*0.8 - fall*3
        var twist = load*0.59 + jab*0.46 - strike*0.46
        var pitch: Float = 0.1 + load*0.18 - recoil*0.55 - fall*1.48
        var lean = -strike*0.12
        var lift: Float = 0
        switch move {
        case .flying:
            lift = leap*6
            pitch -= strike*0.54
            twist = -strike*0.26
        case .spin:
            lift = leap*2
            lean = strike*0.52
            twist = -strike*0.18
        case .hammer:
            lift = leap*4.5
            pitch += strike*0.32 - windup*0.38
            twist = 0
            lean = 0
        case .hook:
            twist = windup*0.81 - strike*0.75
            lean = windup*0.24 - strike*0.26
        case .rising:
            pitch += windup*0.32 - strike*0.17
            lift = strike*1.8
        default: break
        }
        pivot.position.y = lift + (move == .rising ? recoil*2.6 : 0)
        pivot.orientation = simd_quatf(angle:spin ? turn * 2 * .pi : 0, axis:[0,1,0])
        chest.position = [spin ? -strike*1.8 : 0,hip,0]
        chest.orientation = simd_quatf(angle:twist,axis:[0,1,0])
            * simd_quatf(angle:pitch,axis:[1,0,0])
            * simd_quatf(angle:lean,axis:[0,0,1])
        head.orientation = simd_quatf(angle:-twist*0.8,axis:[0,1,0])
            * simd_quatf(angle:-pitch*0.65-recoil*0.45,axis:[1,0,0])
        tail.orientation = simd_quatf(angle:sin(time*3)*0.32-twist,axis:[0,1,0])
            * simd_quatf(angle:0.25+leap*0.5+recoil*0.3,axis:[1,0,0])

        for i in 0...1 {
            let s: Float = i == 0 ? -1 : 1
            let guardHand = Point3(s*6,5+breath*0.38,6-s*load*3)
            let balance = Point3(s*10,5+s*2,-3)
            var fist = mix(guardHand,balance,spin || flying ? chamber : recoil)
            var elbow = Point3(s*7,1,1-load*s*2)
            switch move {
            case .combo:
                let punch = i == 0 ? jab : strike
                fist = mix(fist,[s*6,7,13],punch)
                elbow = mix(elbow,[s*6.5,6,6.5],punch)
            case .hook where i == 1:
                let arc = sin(strike * .pi)
                fist = mix(fist,[8,9,10],strike) + [arc*5,arc*2,0]
                elbow = mix(elbow,[11,8,2],strike)
            case .rising where i == 1:
                fist = mix(mix(fist,[7,-1,4],windup),[6,10,13],strike)
                elbow = mix(elbow,[7,4,8],strike)
            case .hammer:
                fist = mix(mix(fist,[s*5,17,4],windup),[s*3,13,9],strike)
                elbow = mix(mix(elbow,[s*9,11,0],windup),[s*7,10,5],strike)
            default: break
            }
            fist = mix(fist,[s*2.7,10,7],guardPose)
            elbow = mix(elbow,[s*5,4,5],guardPose)
            limbs[i*2].bend([s*5,6,0],elbow,fist)
            let step = stride*s
            var knee = Point3(s*3.6,hip*0.58,3+step*2)
            var foot = Point3(s*4,2.5+max(0,step)*2,s+step*4)
            let kick: Float = (spin || flying) && i == 1 ? strike : 0
            if (spin || flying) && i == 1 {
                knee = mix(knee,[6,10,6],chamber)
                foot = mix(foot,[5,6,2],chamber)
                knee = mix(knee,spin ? [9,11,0] : [3,11,8],kick)
                foot = mix(foot,spin ? [16,14,0] : [1,13,15],kick)
            } else if flying || move == .hammer {
                foot = mix(foot,[s*4,5,-4],leap)
            }
            let leg = limbs[i*2+1]
            leg.bend([s*3,hip,0],knee,foot)
            leg.tip.orientation = simd_quatf(angle:spin ? kick * .pi/2 : 0,axis:[0,1,0])
        }
        let early = move == .combo && h < Technique.impactTime
        let elapsed = h - (early ? Technique.jabTime : Technique.impactTime)
        flash.isEnabled = elapsed >= 0 && elapsed < 0.105
        if flash.isEnabled {
            flash.position = [0,early ? 15 : move?.height ?? 15,6]
            flash.scale = Point3(repeating:(early ? 0.8 : 1.3)*(1-smooth(0.015,0.105,elapsed)))
        }
    }
}

func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let v = min(1,max(0,(x-a)/(b-a)))
    return v*v*(3-2*v)
}

func mix(_ a: Point3, _ b: Point3, _ t: Float) -> Point3 { a+(b-a)*t }
