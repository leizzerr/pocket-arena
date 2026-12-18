import Foundation

enum Critter: String, CaseIterable, Sendable {
    case moss, ember, drop, flint

    var title: String {
        switch self {
        case .moss: "Мох"
        case .ember: "Искра"
        case .drop: "Капля"
        case .flint: "Кремень"
        }
    }
}

enum Technique: String {
    case combo = "Двойка"
    case rising = "Апперкот"
    case hook = "Боковой удар"
    case spin = "Вертушка"
    case flying = "Удар ногой в прыжке"
    case hammer = "Двойной молот"

    var duration: TimeInterval {
        switch self {
        case .combo: 1.48
        case .hammer: 1.55
        case .spin, .flying: 1.34
        case .hook, .rising: 1.18
        }
    }

    var reach: Float {
        switch self {
        case .spin: 24
        case .flying: 23
        case .hook, .hammer: 20
        default: 22
        }
    }

    static let jabTime: Float = 0.34
    static let impactTime: Float = 0.54

    var height: Float {
        switch self {
        case .hammer: 22
        case .flying, .rising: 19
        case .hook: 17
        default: 15
        }
    }
}

extension Critter {
    var moves: [Technique] {
        switch self {
        case .moss: [.combo, .rising, .hook, .flying]
        case .drop: [.spin, .flying, .combo, .rising]
        case .ember: [.flying, .hook, .spin, .combo]
        case .flint: [.hammer, .rising, .combo, .hook]
        }
    }
}

extension Critter {
    var beats: Critter {
        switch self {
        case .moss: .flint
        case .ember: .moss
        case .drop: .ember
        case .flint: .drop
        }
    }
    var skill: String {
        switch self {
        case .moss: "Лечение +7"
        case .drop: "Заморозка"
        case .ember: "Поджог"
        case .flint: "Броня"
        }
    }
}

struct ArenaCombat {
    enum Team { case player, opponent }
    enum Phase { case playerTurn, opponentTurn, won, lost }
    enum Action { case quick, heavy, skill
        var cost: Int { self == .quick ? 0 : self == .heavy ? 2 : 3 }
    }
    enum Defense: Equatable {
        case none, block, parry, dodge(Int)
        var dodged: Bool {
            if case .dodge = self { return true }
            return false
        }
    }

    struct Fighter: Identifiable {
        let id: Int
        let kind: Critter
        let team: Team
        let maxHealth: Int
        let damage: Int
        var health: Int
        var turns = 0
        var energy = 2
        var burning = 0
        var armored = false
        var frozen = false
        var alive: Bool { health > 0 }
    }

    struct Attack {
        let attacker: Int
        let target: Int
        let technique: Technique
        let action: Action
        let damage: Int
        var firstContact: Float { technique == .combo ? Technique.jabTime : Technique.impactTime }
        func total(_ defense: Defense) -> Int {
            switch defense {
            case .none: damage
            case .block: damage / 2
            default: 0
            }
        }
        func jab(_ defense: Defense) -> Int {
            technique == .combo ? total(defense) / 3 : 0
        }
    }

    let wave: Int
    var boss: Bool { wave.isMultiple(of: 5) }
    private(set) var fighters: [Fighter]
    private(set) var phase: Phase = .playerTurn
    private(set) var selected = 0

    init(wave: Int = 1) {
        self.wave = wave
        let extra = min(18, (wave-1)*2)
        let power = min(5, wave/2)
        let elite = wave.isMultiple(of: 5)
        let stoneHP = 33 + extra + (elite ? 16 : 0)
        fighters = [
            Fighter(id: 0, kind: .moss, team: .player, maxHealth: 34, damage: 10, health: 34),
            Fighter(id: 1, kind: .drop, team: .player, maxHealth: 28, damage: 12, health: 28),
            Fighter(id: 2, kind: .ember, team: .opponent, maxHealth: 29+extra, damage: 9+power, health: 29+extra),
            Fighter(id: 3, kind: .flint, team: .opponent, maxHealth: stoneHP, damage: 8+power+(elite ? 2 : 0), health: stoneHP)
        ]
    }

    mutating func select(_ id: Int) {
        guard phase == .playerTurn, fighters.indices.contains(id), fighters[id].team == .player,
              fighters[id].alive else { return }
        selected = id
    }

    func attack(_ target: Int, action: Action) -> Attack? {
        guard phase == .playerTurn, fighters.indices.contains(target), fighters[target].team == .opponent,
              fighters[target].alive, fighters[selected].energy >= action.cost else { return nil }
        return plan(selected, target, action)
    }

    private func plan(_ source: Int, _ target: Int, _ action: Action) -> Attack {
        let actor = fighters[source], victim = fighters[target]
        let moves = actor.kind.moves
        let move = moves[actor.turns % moves.count]
        let bonus = actor.kind.beats == victim.kind ? 3 : 0
        let strength = actor.damage + bonus + (action == .heavy ? 4 : action == .skill ? -3 : 0)
        let damage = max(1, strength - (victim.armored ? 5 : 0))
        return Attack(attacker: source, target: target, technique: move, action: action,
                      damage: min(victim.health, damage))
    }

    mutating func counterattack() -> Attack? {
        guard phase == .opponentTurn else { return nil }
        let ready = fighters.filter { $0.team == .opponent && $0.alive && !$0.frozen }
        for i in fighters.indices { fighters[i].frozen = false }
        let allies = fighters.filter { $0.team == .player && $0.alive }
        var best: Attack?
        var bestScore = Int.min
        for enemy in ready {
            for hero in allies {
                let action: Action
                if enemy.energy >= 3 && (enemy.kind == .flint || hero.burning == 0) {
                    action = .skill
                } else if enemy.energy >= 2 && hero.health <= enemy.damage + 4 {
                    action = .heavy
                } else {
                    action = .quick
                }
                let candidate = plan(enemy.id,hero.id,action)
                let finish = candidate.damage >= hero.health ? 100 : 0
                let score = finish + candidate.damage - enemy.turns*5 - hero.health/8
                if score > bestScore {
                    bestScore = score
                    best = candidate
                }
            }
        }
        if best == nil { endRound() }
        return best
    }

    mutating func applyJab(_ attack: Attack, defense: Defense) {
        fighters[attack.target].health -= attack.jab(defense)
    }

    mutating func resolve(_ attack: Attack, defense: Defense, jabApplied: Bool) -> String {
        let source = attack.attacker, target = attack.target
        let damage = attack.total(defense)
        let actor = fighters[source]
        fighters[source].turns += 1
        fighters[source].energy = min(4,actor.energy - attack.action.cost + (attack.action == .quick ? 1 : 0))
        fighters[target].health -= damage - (jabApplied ? attack.jab(defense) : 0)
        fighters[target].armored = false
        var text = "\(fighters[target].kind.title)  −\(damage) HP"
        if defense == .parry {
            let reflected = min(4,actor.health)
            fighters[source].health -= reflected
            text = "Парирование!  ↩ −\(reflected) HP"
        } else if defense.dodged {
            fighters[target].energy -= 1
            text = "Уклонение!"
        } else if defense == .block {
            text = "Блок  −\(damage) HP"
        }
        if attack.action == .skill && damage > 0 {
            switch actor.kind {
            case .moss:
                let heal = min(7,actor.maxHealth-actor.health)
                fighters[source].health += heal
                text += "   +\(heal) HP Мху"
            case .drop:
                fighters[target].frozen = true
                text += "  ❄"
            case .ember:
                if defense == .none { fighters[target].burning = 2 }
            case .flint:
                fighters[source].armored = true
            }
        }
        if !fighters.contains(where: { $0.alive && $0.team == .opponent }) {
            phase = .won
        } else if actor.team == .player {
            phase = .opponentTurn
        } else {
            endRound()
        }
        return text
    }

    private mutating func endRound() {
        for i in fighters.indices where fighters[i].burning > 0 {
            fighters[i].health = max(0,fighters[i].health-2)
            fighters[i].burning -= 1
        }
        guard let survivor = fighters.first(where: { $0.team == .player && $0.alive }) else {
            phase = .lost
            return
        }
        if !fighters[selected].alive { selected = survivor.id }
        phase = .playerTurn
    }
}
