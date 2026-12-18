import ARKit
import Combine
import RealityKit
import SwiftUI
import UIKit

@MainActor
final class ArenaSession: NSObject, ObservableObject {
    enum Phase { case welcome, permission, placing, fighting, unsupported, denied }

    @Published private(set) var phase: Phase = .welcome
    @Published private(set) var cornerCount = 0
    @Published private(set) var canPlace = false
    @Published private(set) var message = ""
    @Published private(set) var combat = ArenaCombat()
    @Published private(set) var animating = false

    @Published private(set) var action = ArenaCombat.Action.quick
    @Published private(set) var defending: Int?
    @Published private(set) var perfectWindow = false
    @Published private(set) var defenseTicks = 0
    private var pausedAt: TimeInterval?

    private struct AttackMotion {
        let attack: ArenaCombat.Attack
        var started: TimeInterval
        var defenseStart: Float = 0
        var defense = ArenaCombat.Defense.none
        var contact: TimeInterval { started + Double(attack.firstContact) * attack.technique.duration }
        var impacted = false
        var jabApplied = false
        func progress(at now: TimeInterval) -> Float {
            min(1, max(0,Float((now - started) / attack.technique.duration)))
        }
    }

    private weak var view: ARView?
    private var anchor: AnchorEntity?
    private var outline: Entity?
    private var pieces: [FighterRig] = []
    private var corners: [SIMD3<Float>] = []
    private var arena: ArenaGeometry?
    private var attackMotion: AttackMotion?
    private var clock: AnyCancellable?
    private var foreground = true
    private var started = false
    private var nextRaycast = TimeInterval.zero

    func requestStart() {
        guard ARWorldTrackingConfiguration.isSupported else {
            phase = .unsupported
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            phase = .placing
            message = "Наведи камеру на пол и дождись готовности прицела."
        case .notDetermined:
            phase = .permission
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    if granted { self.requestStart() }
                    else { self.phase = .denied }
                }
            }
        default:
            phase = .denied
        }
    }

    func attach(_ view: ARView) {
        self.view = view
        view.automaticallyConfigureSession = false
        view.renderOptions.insert(.disableMotionBlur)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        view.addGestureRecognizer(tap)
        runIfReady()
        clock = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.update() }
    }

    func setForeground(_ active: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if !active && foreground { pausedAt = now }
        if active, let pausedAt {
            attackMotion?.started += now - pausedAt
            self.pausedAt = nil
        }
        foreground = active
        if active {
            if phase == .denied, AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
                requestStart()
            }
            runIfReady()
        } else {
            view?.session.pause()
            canPlace = false
        }
    }

    private func runIfReady() {
        guard foreground, let view, phase == .placing || phase == .fighting else { return }
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = .horizontal
        view.session.run(configuration, options: started ? [] : [.resetTracking, .removeExistingAnchors])
        started = true
    }

    func placeCorner() {
        guard phase == .placing, corners.count < 4, let position = floorAtReticle() else {
            message = "Наведись на распознанный участок пола."
            return
        }
        if corners.contains(where: {
            ArenaGeometry.groundDistance($0, position) < ArenaGeometry.minimumSpacing
        }) {
            message = "Этот угол слишком близко к другому. Поставь его чуть дальше."
            return
        }
        if let first = corners.first, abs(position.y - first.y) > ArenaGeometry.maximumHeightDifference {
            message = "Все углы должны быть на одной поверхности."
            return
        }
        let proposal = corners + [position]
        if proposal.count == 4, ArenaGeometry(proposal) == nil {
            message = "Отмечай углы по кругу. Арена должна быть достаточно широкой."
            return
        }
        corners = proposal
        rebuildOutline()
        message = corners.count == 4 ? "Арена готова. Начинай бой."
            : "Поставь угол \(corners.count + 1) по периметру."
        if corners.count == 4 { canPlace = false }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    func undoCorner() {
        guard phase == .placing, !corners.isEmpty else { return }
        corners.removeLast()
        rebuildOutline()
        message = "Поставь угол \(corners.count + 1) по периметру."
    }

    func beginBattle(wave: Int = 1) {
        guard let arena = ArenaGeometry(corners), let anchor else { return }
        self.arena = arena
        removePieces()
        combat = ArenaCombat(wave: wave)
        action = .quick
        defending = nil
        perfectWindow = false
        phase = .fighting
        message = "Коснись соперника, чтобы атаковать."
        for fighter in combat.fighters {
            let rig = FighterRig(fighter)
            rig.root.position = position(for: fighter.id, in: arena)
            anchor.addChild(rig.root)
            pieces.append(rig)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func redrawArena() {
        removePieces()
        arena = nil
        corners = []
        rebuildOutline()
        phase = .placing
        message = "Наведи камеру на пол и поставь первый угол."
    }

    func select(_ id: Int) {
        guard phase == .fighting, !animating else { return }
        let before = combat.selected
        combat.select(id)
        if combat.selected != before {
            action = .quick
            message = "Выбран \(combat.fighters[id].kind.title). Коснись соперника."
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    func choose(_ choice: ArenaCombat.Action) {
        guard !animating, combat.phase == .playerTurn else { return }
        let hero = combat.fighters[combat.selected]
        guard hero.energy >= choice.cost else { return }
        action = choice
        message = choice == .skill && hero.kind == .drop
            ? "Выбери врага, который пропустит ответ." : "Коснись цели. Показан ожидаемый урон."
    }

    func attack(_ target: Int) {
        guard phase == .fighting, !animating, let attack = combat.attack(target,action:action) else { return }
        play(attack, at: ProcessInfo.processInfo.systemUptime)
    }

    private func play(_ attack: ArenaCombat.Attack, at now: TimeInterval) {
        let actor = combat.fighters[attack.attacker]
        let reply = actor.team == .opponent
        attackMotion = AttackMotion(attack: attack, started: now + (reply ? 0.62 : 0))
        animating = true
        perfectWindow = false
        defenseTicks = 0
        defending = reply ? attack.target : nil
        let move = attack.action == .skill ? actor.kind.skill : attack.technique.rawValue
        message = actor.kind.title + " • " + move
        if reply {
            message += " → " + combat.fighters[attack.target].kind.title
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    func defend(swipe: Int = 0) {
        guard let id = defending, let motion = attackMotion, foreground else { return }
        let remaining = motion.contact - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { return }
        if swipe != 0 {
            guard combat.fighters[id].energy > 0 else {
                message = "Нет энергии для уклонения. Жми блок!"
                return
            }
            attackMotion?.defense = .dodge(swipe)
            message = "Уклонение"
        } else {
            attackMotion?.defense = remaining <= 0.3 ? .parry : .block
            message = remaining <= 0.3 ? "Парирование!" : "Блок • −50% урона"
        }
        attackMotion?.defenseStart = motion.progress(at: ProcessInfo.processInfo.systemUptime)
        defending = nil
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func update() {
        guard foreground, view != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if phase == .placing, now >= nextRaycast {
            nextRaycast = now + 0.14
            let ready = corners.count < 4 && floorAtReticle() != nil
            if canPlace != ready { canPlace = ready }
        }
        guard phase == .fighting, let arena else { return }
        if let motion = attackMotion, !motion.impacted {
            let progress = motion.progress(at: now)
            if defending != nil {
                let window = motion.contact - motion.started + 0.62
                let ticks = Int(40 * min(1,max(0,1-(motion.contact-now)/window)))
                if ticks != defenseTicks { defenseTicks = ticks }
                if now >= motion.contact { defending = nil }
                else if !perfectWindow && motion.contact-now <= 0.3 {
                    perfectWindow = true
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
            if progress >= Technique.impactTime {
                attackMotion?.impacted = true
                message = combat.resolve(motion.attack, defense: motion.defense, jabApplied: motion.jabApplied)
                UIImpactFeedbackGenerator(style: motion.defense.dodged ? .light : .heavy).impactOccurred()
            } else if motion.attack.technique == .combo, !motion.jabApplied,
                      progress >= Technique.jabTime {
                attackMotion?.jabApplied = true
                combat.applyJab(motion.attack, defense: motion.defense)
                if motion.attack.jab(motion.defense) > 0 {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            }
        }
        if let motion = attackMotion, motion.progress(at: now) >= 1 {
            attackMotion = nil
            let awaitingReply = combat.phase == .opponentTurn
            if let reply = combat.counterattack() {
                play(reply, at: now)
            } else {
                action = .quick
                animating = false
                if awaitingReply { message = "Заморозка! Твой ход." }
                if combat.phase == .won || combat.phase == .lost {
                    UINotificationFeedbackGenerator().notificationOccurred(combat.phase == .won ? .success : .warning)
                }
            }
        }

        let t = attackMotion?.progress(at: now) ?? 0
        let move = attackMotion?.attack.technique
        let approach = smooth(0.06, move == .combo ? 0.34 : 0.51, t) - smooth(0.59, 0.98, t)
        let facing = smooth(0,0.18,t) - smooth(0.79,1,t)
        let jab = move == .combo ? smooth(0.34,0.38,t) - smooth(0.39,0.49,t) : 0
        let recoil = smooth(0.54,0.63,t) - smooth(0.65,0.94,t)
        let clock = Float(now.truncatingRemainder(dividingBy: 1024))
        for (index, rig) in pieces.enumerated() {
            let attacker = attackMotion?.attack.attacker == index
            let victim = attackMotion?.attack.target == index
            let alive = combat.fighters[index].alive
            rig.root.isEnabled = alive || victim || attacker
            guard rig.root.isEnabled else { continue }
            let rest = position(for: index, in: arena)
            let opposite = position(for: (index + 2) % 4, in: arena)
            let forward = opposite - rest
            var yaw = atan2(forward.x,forward.z)
            var next = rest
            let size: Float = combat.boss && index == 3 ? 1.24 : 1
            var scale = size
            var guardPose: Float = 0
            let defense = attackMotion?.defense ?? .none
            let avoided = defense.dodged || defense == .parry
            if let motion = attackMotion, attacker || victim {
                let other = attacker ? motion.attack.target : motion.attack.attacker
                let delta = position(for: other, in: arena) - rest
                let distance = max(0.0001,simd_length(delta))
                let angle = atan2(delta.x,delta.z) - yaw
                yaw += atan2(sin(angle),cos(angle))*facing
                if attacker {
                    let reach = FighterRig.unit * motion.attack.technique.reach
                    next += delta * (approach * max(0,1-reach/distance))
                } else {
                    let start = min(motion.defenseStart,motion.attack.firstContact-0.001)
                    let evade = smooth(start,min(start+0.1,motion.attack.firstContact),t) - smooth(0.61,0.85,t)
                    if case .dodge(let side) = defense {
                        let cameraRight = view?.cameraTransform.matrix.columns.0 ?? SIMD4<Float>(1,0,0,0)
                        next += Point3(cameraRight.x,0,cameraRight.z) * (Float(side)*0.115*evade)
                    } else if defense != .none {
                        guardPose = evade
                    }
                    if !avoided { next -= delta * ((0.035*recoil + 0.012*jab)/distance) }
                }
                if !alive { scale *= 1-smooth(0.81,1,t)*0.999 }
            }
            rig.root.position = next
            rig.root.scale = Point3(repeating:scale)
            rig.root.orientation = simd_quatf(angle:yaw,axis:[0,1,0])
            rig.marker.isEnabled = combat.selected == index
            rig.pose(time:clock+Float(index), move: move, attack:attacker ? t : 0,
                     hit:(victim && !avoided) || (attacker && defense == .parry) ? t : 0,
                     defeated:!alive, guardPose:guardPose)
        }
    }

    private func position(for id: Int, in arena: ArenaGeometry) -> SIMD3<Float> {
        let u: Float = id.isMultiple(of: 2) ? 0.26 : 0.74
        let v: Float = id < 2 ? 0.25 : 0.75
        return arena.point(u: u, v: v, lift: 0.002)
    }

    @objc private func handleTap(_ tap: UITapGestureRecognizer) {
        guard phase == .fighting, !animating, let view,
              let frame = view.session.currentFrame,
              case .normal = frame.camera.trackingState,
              let entity = view.entity(at: tap.location(in: view)),
              entity.name.hasPrefix("fighter-"),
              let id = Int(entity.name.dropFirst("fighter-".count)), combat.fighters.indices.contains(id) else { return }
        if combat.fighters[id].team == .player { select(id) }
        else { attack(id) }
    }

    private func floorAtReticle() -> SIMD3<Float>? {
        guard foreground, let view, view.bounds.width > 0,
              let frame = view.session.currentFrame,
              case .normal = frame.camera.trackingState else { return nil }

        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        guard let transform = view.raycast(from: center, allowing: .existingPlaneGeometry, alignment: .horizontal)
            .first?.worldTransform else { return nil }
        let point = transform.columns.3
        return [point.x, point.y, point.z]
    }

    private func rebuildOutline() {
        outline?.removeFromParent()
        if anchor == nil, let view {
            let root = AnchorEntity(world: SIMD3<Float>.zero)
            view.scene.addAnchor(root)
            anchor = root
        }
        let group = Entity()
        anchor?.addChild(group)
        outline = group
        cornerCount = corners.count
        let lime = UIColor(red: 0.73, green: 1, blue: 0.42, alpha: 1)
        let surface = ArenaGeometry(corners)?.elevation
        for (index, corner) in corners.enumerated() {
            let point = SIMD3<Float>(corner.x, surface ?? corner.y, corner.z)
            let marker = plate(color: .white, size: [0.10, 0.035, 0.10], corner: 0.016)
            marker.position = point + [0, 0.019, 0]
            group.addChild(marker)
            if index > 0 { addEdge(corners[index - 1], corner, height: surface, color: lime, to: group) }
        }
        if corners.count == 4 { addEdge(corners[3], corners[0], height: surface, color: lime, to: group) }
    }

    private func addEdge(_ a: SIMD3<Float>, _ b: SIMD3<Float>, height: Float?,
                         color: UIColor, to group: Entity) {
        let edge = plate(color: color, size: [0.025, 0.009, ArenaGeometry.groundDistance(a, b)], corner: 0.004)
        edge.position = (a + b) * 0.5
        edge.position.y = (height ?? max(a.y, b.y)) + 0.012
        edge.orientation = simd_quatf(angle: atan2(b.x - a.x, b.z - a.z), axis: [0, 1, 0])
        group.addChild(edge)
    }

    private func plate(color: UIColor, size: SIMD3<Float>, corner: Float) -> ModelEntity {
        ModelEntity(mesh: .generateBox(size: size, cornerRadius: corner), materials: [UnlitMaterial(color: color)])
    }

    private func removePieces() {
        pieces.forEach { $0.root.removeFromParent() }
        pieces = []
        attackMotion = nil
        animating = false
    }
}
