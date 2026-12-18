import ARKit
import RealityKit
import SwiftUI
import UIKit

@main
struct PocketArenaApp: App {
    var body: some SwiftUI.Scene {
        WindowGroup { ArenaScreen() }
    }
}

private struct ArenaScreen: View {
    @StateObject private var game = ArenaSession()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    private let lime = Color(red: 0.76, green: 1.0, blue: 0.45)
    private let night = Color(red: 0.045, green: 0.08, blue: 0.09)

    var body: some View {
        ZStack {
            night.ignoresSafeArea()
            switch game.phase {
            case .placing, .fighting:
                cameraScreen
            default:
                welcomeScreen
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: scenePhase, initial: true) { _, value in
            game.setForeground(value == .active)
        }
    }

    private var welcomeScreen: some View {
        VStack(alignment: .leading, spacing: 22) {
            Spacer(minLength: 20)
            ZStack {
                Circle().stroke(lime.opacity(0.13), lineWidth: 1).frame(width: 188, height: 188)
                Circle().stroke(lime.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
                    .frame(width: 150, height: 150)
                RoundedRectangle(cornerRadius: 22)
                    .fill(lime.opacity(0.14))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(lime, lineWidth: 2))
                    .frame(width: 100, height: 100)
                    .rotationEffect(.degrees(45))
                Image(systemName: "viewfinder")
                    .font(.system(size: 52, weight: .light))
                    .foregroundStyle(lime)
            }
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            Spacer(minLength: 12)

            Text("Карманная\nарена")
                .font(.system(size: 54, weight: .black, design: .rounded))
                .lineSpacing(-7)
                .minimumScaleFactor(0.65)
                .accessibilityAddTraits(.isHeader)
            Text(welcomeMessage)
                .font(.body)
                .foregroundStyle(.white.opacity(0.72))
                .fixedSize(horizontal: false, vertical: true)

            if game.phase == .denied {
                primary("Открыть настройки", icon: "gearshape") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } else if game.phase == .permission {
                primary("Ожидаем разрешение", icon: "camera", enabled: false) {}
            } else if game.phase == .welcome {
                primary("Разметить арену", icon: "camera.viewfinder") { game.requestStart() }
            }
        }
        .padding(26)
        .padding(.bottom, 12)
    }

    private var welcomeMessage: String {
        switch game.phase {
        case .unsupported: "Для этой игры нужен iPhone с поддержкой ARKit и рабочей камерой."
        case .denied: "Разреши доступ к камере в настройках, чтобы поставить арену в комнате."
        default: "Отметь четыре угла в комнате. На арене сразу начнётся бой двух команд."
        }
    }

    private var cameraScreen: some View {
        ZStack {
            ArenaCamera(game: game).ignoresSafeArea()
            LinearGradient(stops: [
                .init(color: .black.opacity(0.72), location: 0),
                .init(color: .clear, location: 0.33),
                .init(color: .clear, location: 0.62),
                .init(color: .black.opacity(0.84), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            if game.phase == .placing {
                if game.cornerCount < 4 { reticle.ignoresSafeArea().allowsHitTesting(false) }
                placementHud
            } else {
                battleHud
            }
        }
    }

    private var reticle: some View {
        let color = game.canPlace ? lime : .white
        return ZStack {
            Circle().stroke(color.opacity(0.95), lineWidth: 2).frame(width: 58, height: 58)
            Circle().fill(color).frame(width: 5, height: 5)
        }
        .shadow(color: .black.opacity(0.8), radius: 5)
        .accessibilityHidden(true)
    }

    private var placementHud: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Разметка арены").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(game.cornerCount) / 4")
                    .font(.system(.headline, design: .monospaced))
                    .foregroundStyle(lime)
                    .padding(10)
                    .background(.black.opacity(0.48), in: Capsule())
            }
            .allowsHitTesting(false)
            Spacer()
            Text(game.message)
                .font(.callout.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("arenaMessage")
            HStack(spacing: 10) {
                if game.cornerCount > 0 {
                    Button(action: game.undoCorner) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.title3.bold())
                            .frame(width: 56, height: 56)
                            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 17))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Убрать последний угол")
                }

                if game.cornerCount == 4 {
                    primary("Начать бой", icon: "bolt.fill") { game.beginBattle() }
                } else {
                    primary("Поставить угол", icon: "plus", enabled: game.canPlace) { game.placeCorner() }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var battleHud: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                teamPanel(.player, title: "Твои", color: .mint)
                teamPanel(.opponent, title: game.combat.boss ? "Босс • \(game.combat.wave)" : "Волна \(game.combat.wave)", color: .orange)
            }

            if game.defending != nil {
                Color.clear.contentShape(Rectangle())
                    .gesture(dodgeGesture)
            } else {
                Spacer()
            }

            if !game.animating, game.combat.phase == .won || game.combat.phase == .lost {
                VStack(alignment: .leading, spacing: 12) {
                    Text(game.combat.phase == .won ? "Победа!" : "Поражение")
                        .font(.largeTitle.bold())
                    if game.combat.phase == .won {
                        primary("Волна \(game.combat.wave + 1)", icon: "arrow.right") {
                            game.beginBattle(wave: game.combat.wave + 1)
                        }
                    } else {
                        primary("Повторить волну",icon:"arrow.clockwise") {
                            game.beginBattle(wave: game.combat.wave)
                        }
                    }
                    Button("Начать с первой волны") { game.beginBattle() }
                        .frame(maxWidth:.infinity,minHeight:36)
                    Button("Разметить другую арену") { game.redrawArena() }
                        .font(.callout.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .buttonStyle(.plain)
                }
                .padding(18)
                .background(night.opacity(0.93), in: RoundedRectangle(cornerRadius: 23))
            } else {
                if game.defending != nil {
                    VStack(spacing: 6) {
                        Text(game.message).font(.subheadline.bold())
                        ProgressView(value:Double(game.defenseTicks),total:40)
                            .tint(game.perfectWindow ? lime : .orange)
                        Text("Свайп в сторону • 1 ⚡   или блок на зелёном")
                            .font(.caption)
                        Button { game.defend() } label: {
                            Label(game.perfectWindow ? "Парировать!" : "Блок  −50%", systemImage:"shield.fill")
                                .font(.headline.bold())
                                .frame(maxWidth:.infinity,minHeight:55)
                                .foregroundStyle(night)
                                .background(game.perfectWindow ? lime : Color.orange, in: RoundedRectangle(cornerRadius:15))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(night.opacity(0.92), in: RoundedRectangle(cornerRadius:18))
                    .simultaneousGesture(dodgeGesture)
                } else if !game.animating {
                    controls
                } else {
                HStack(spacing: 10) {
                    Image(systemName: game.animating ? "bolt.fill" : "hand.tap")
                        .foregroundStyle(lime)
                    Text(game.message).font(.callout.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .padding(15)
                .background(night.opacity(0.86), in: RoundedRectangle(cornerRadius: 17))
                .allowsHitTesting(false)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var dodgeGesture: some Gesture {
        DragGesture(minimumDistance: 18).onEnded { value in
            let shift = value.translation
            if abs(shift.width) > max(30,abs(shift.height)) {
                game.defend(swipe: shift.width < 0 ? -1 : 1)
            }
        }
    }

    private var controls: some View {
        let hero = game.combat.fighters[game.combat.selected]
        return VStack(spacing: 8) {
            HStack {
                Text(hero.kind.title).bold()
                Text("⚡ \(hero.energy)/4").foregroundStyle(lime)
                Spacer()
                Text("+3 против • " + hero.kind.beats.title)
            }
            .font(.subheadline)
            HStack(spacing: 6) {
                choice(.quick,"Быстрый","+1 ⚡")
                choice(.heavy,"Сильный","−2 ⚡")
                choice(.skill,hero.kind.skill,"−3 ⚡")
            }
            Text(game.message).font(.caption.weight(.medium)).lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .padding(12)
        .background(night.opacity(0.92), in: RoundedRectangle(cornerRadius:18))
    }

    private func choice(_ action: ArenaCombat.Action, _ title: String, _ cost: String) -> some View {
        let active = game.action == action
        let available = game.combat.fighters[game.combat.selected].energy >= action.cost
        return Button { game.choose(action) } label: {
            VStack(spacing:3) {
                Text(title).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.68)
                Text(cost).font(.caption.bold())
            }
            .frame(maxWidth:.infinity,minHeight:54)
            .foregroundStyle(active ? night : Color.white)
            .background(active ? lime : Color.white.opacity(0.14),in:RoundedRectangle(cornerRadius:12))
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .opacity(available ? 1 : 0.53)
    }

    private func teamPanel(_ team: ArenaCombat.Team, title: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(color)
                .padding(.horizontal, 4)
            ForEach(game.combat.fighters.filter { $0.team == team }) { fighter in
                Button {
                    if team == .player { game.select(fighter.id) }
                    else { game.attack(fighter.id) }
                } label: {
                    fighterRow(fighter, color: color)
                }
                .buttonStyle(.plain)
                .disabled(!fighter.alive || game.animating || game.combat.phase != .playerTurn)
                .accessibilityLabel("\(fighter.kind.title), \(fighter.health) из \(fighter.maxHealth) здоровья")
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(night.opacity(0.85), in: RoundedRectangle(cornerRadius: 16))
    }

    private func fighterRow(_ fighter: ArenaCombat.Fighter, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(fighter.kind.title).lineLimit(1).minimumScaleFactor(0.65)
                if fighter.burning > 0 { Text("🔥") }
                if fighter.armored { Image(systemName:"shield.fill") }
                if fighter.frozen { Image(systemName:"snowflake") }
                if game.combat.boss && fighter.id == 3 { Image(systemName:"crown.fill") }
                Spacer(minLength: 3)
                if !game.animating, let preview = game.combat.attack(fighter.id,action:game.action) {
                    Text("−\(preview.damage)").foregroundStyle(.orange)
                }
                Text("\(fighter.health)").monospacedDigit()
            }
            .font(.caption.weight(.semibold))
            ProgressView(value: Double(fighter.health), total: Double(fighter.maxHealth))
                .tint(color)
        }
        .padding(5)
        .background(fighter.id == game.defending ? Color.orange.opacity(0.36) : fighter.id == game.combat.selected ? color.opacity(0.17) : .clear,
                    in: RoundedRectangle(cornerRadius: 7))
        .opacity(fighter.alive ? 1 : 0.53)
        .contentShape(Rectangle())
    }

    private func primary(_ title: String, icon: String, enabled: Bool = true,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline.weight(.bold))
                .frame(maxWidth: .infinity, minHeight: 56)
                .foregroundStyle(enabled ? night : .white.opacity(0.72))
                .background(enabled ? lime : night.opacity(0.83), in: RoundedRectangle(cornerRadius: 17))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

private struct ArenaCamera: UIViewRepresentable {
    let game: ArenaSession

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        game.attach(view)
        return view
    }

    func updateUIView(_ uiView: ARView, context: Context) {}
}
