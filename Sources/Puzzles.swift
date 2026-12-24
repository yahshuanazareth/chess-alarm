import SwiftUI

/// Boards are 64 characters from a8 to h1, "." for empty. Legal moves come precomputed.
struct PuzzleStep: Codable, Equatable {
    var board: String
    var legal: [String]
    var best: String
    var after: String
    var reply: String?
}

struct Puzzle: Codable, Equatable, Identifiable {
    var id: String
    var white: Bool
    var steps: [PuzzleStep]
}

final class PuzzleBook {
    static let shared = PuzzleBook()
    private let puzzles: [String: [Puzzle]]

    private init() {
        guard let url = Bundle.main.url(forResource: "puzzles", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: [Puzzle]].self, from: data) else {
            puzzles = [:]
            return
        }
        puzzles = decoded
    }

    /// Random puzzles, skipping ones you've had recently.
    func pick(_ level: PuzzleLevel, count: Int) -> [Puzzle] {
        let pool = puzzles[level.rawValue] ?? []
        var recent = Store.load([String].self, "recentPuzzles") ?? []
        var fresh = pool.filter { !recent.contains($0.id) }
        if fresh.count < count { fresh = pool }
        let chosen = Array(fresh.shuffled().prefix(count))
        recent = Array((recent + chosen.map(\.id)).suffix(40))
        Store.save(recent, "recentPuzzles")
        return chosen
    }
}

struct PuzzleView: View {
    let puzzle: Puzzle
    let onTouch: () -> Void
    let onSolved: () -> Void
    let onSwap: () -> Void

    @State private var step = 0
    @State private var board: [Character] = []
    @State private var selected: Int?
    @State private var lastMove: [Int] = []
    @State private var message = ""
    @State private var wrong = 0
    @State private var busy = false

    init(puzzle: Puzzle, onTouch: @escaping () -> Void, onSolved: @escaping () -> Void, onSwap: @escaping () -> Void) {
        self.puzzle = puzzle
        self.onTouch = onTouch
        self.onSolved = onSolved
        self.onSwap = onSwap
    }

    private var movesLeft: Int { puzzle.steps.count - step }

    var body: some View {
        VStack(spacing: 16) {
            Text("\(puzzle.white ? "White" : "Black") to move, mate in \(movesLeft)")
                .font(.title3.bold())
            boardView
            Text(message.isEmpty ? " " : message)
                .font(.headline)
                .foregroundStyle(.orange)
        }
        .onAppear { board = Array(puzzle.steps[0].board) }
    }

    private var boardView: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 8), spacing: 0) {
            ForEach(0..<64, id: \.self) { slot in
                // Turn the board round when you play Black.
                square(puzzle.white ? slot : 63 - slot)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func square(_ i: Int) -> some View {
        let light = (i / 8 + i % 8) % 2 == 0
        let piece: Character = i < board.count ? board[i] : "."
        let isTarget = targets.contains(i)
        return ZStack {
            Rectangle().fill(light ? Color(red: 0.93, green: 0.89, blue: 0.80) : Color(red: 0.45, green: 0.56, blue: 0.68))
            if lastMove.contains(i) { Rectangle().fill(.yellow.opacity(0.4)) }
            if selected == i { Rectangle().fill(.green.opacity(0.5)) }
            if piece != ".", let image = UIImage(named: Self.imageName(piece)) {
                Image(uiImage: image).resizable().scaledToFit().padding(2)
            }
            if isTarget {
                if piece == "." {
                    Circle().fill(.black.opacity(0.28)).scaleEffect(0.32)
                } else {
                    Circle().strokeBorder(.black.opacity(0.4), lineWidth: 4)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .contentShape(Rectangle())
        .onTapGesture { tap(i) }
        .accessibilityElement()
        .accessibilityLabel("\(Self.name(i)) \(Self.pieceName(piece))")
        .accessibilityAddTraits(.isButton)
    }

    private var targets: Set<Int> {
        guard let selected, !busy else { return [] }
        let from = Self.name(selected)
        return Set(puzzle.steps[step].legal.filter { $0.hasPrefix(from) }.compactMap { Self.squares($0).last })
    }

    private func tap(_ i: Int) {
        onTouch()
        guard !busy else { return }
        if let from = selected, targets.contains(i) {
            attempt(Self.name(from) + Self.name(i))
        } else if puzzle.steps[step].legal.contains(where: { $0.hasPrefix(Self.name(i)) }) {
            selected = i
        } else {
            selected = nil
        }
    }

    private func attempt(_ move: String) {
        let current = puzzle.steps[step]
        selected = nil
        // Pawns always promote to a queen; no puzzle needs anything else.
        let played = current.legal.contains(move) ? move : move + "q"
        guard played == current.best else {
            wrong += 1
            if wrong >= 3 {
                message = "Three misses. New puzzle."
                busy = true
                after(1.5) { onSwap() }
            } else {
                message = "Not that one. Look again."
                busy = true
                after(1.5) { busy = false; message = "" }
            }
            return
        }
        busy = true
        board = Array(current.after)
        lastMove = Self.squares(played)
        guard let reply = current.reply, step + 1 < puzzle.steps.count else {
            message = "Checkmate!"
            after(0.9) { onSolved() }
            return
        }
        message = "Good move"
        after(0.8) {
            step += 1
            board = Array(puzzle.steps[step].board)
            lastMove = Self.squares(reply)
            message = ""
            busy = false
        }
    }

    private func after(_ seconds: Double, _ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: action)
    }

    // Square 0 is a8, square 63 is h1.
    static func name(_ i: Int) -> String {
        let file = Array("abcdefgh")[i % 8]
        return "\(file)\(8 - i / 8)"
    }

    static func squares(_ move: String) -> [Int] {
        let c = Array(move.utf8).map { Int($0) }
        guard c.count >= 4 else { return [] }
        return [(56 - c[1]) * 8 + c[0] - 97, (56 - c[3]) * 8 + c[2] - 97]
    }

    static func imageName(_ p: Character) -> String { (p.isUppercase ? "w" : "b") + p.uppercased() }

    static func pieceName(_ p: Character) -> String {
        let names: [String: String] = ["K": "king", "Q": "queen", "R": "rook", "B": "bishop", "N": "knight", "P": "pawn"]
        guard let n = names[p.uppercased()] else { return "empty" }
        return (p.isUppercase ? "white " : "black ") + n
    }
}
