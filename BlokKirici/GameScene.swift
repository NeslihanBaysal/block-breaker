import SpriteKit
import UIKit

// MARK: - Ad Delegate

protocol GameSceneAdDelegate: AnyObject {
    func requestRewardedAd()
}

// MARK: - Physics

private struct Physics {
    static let none  : UInt32 = 0
    static let ball  : UInt32 = 1 << 0
    static let paddle: UInt32 = 1 << 1
    static let brick : UInt32 = 1 << 2
    static let wall  : UInt32 = 1 << 3
    static let floor : UInt32 = 1 << 4
}

// MARK: - Layout

private enum Layout {
    static let hudHeight:  CGFloat = 70
    static let bannerAdHeight:   CGFloat = 50
    static let paddleBannerGap:  CGFloat = 20
    static let cols:       Int     = 8

    static func paddleY(safeBottomInset: CGFloat) -> CGFloat {
        safeBottomInset + bannerAdHeight + paddleBannerGap
    }
    static let brickH:     CGFloat = 20
    static let brickGap:   CGFloat = 5
    static let sideMargin: CGFloat = 12
    static let rowStride:  CGFloat = brickH + brickGap

    static func brickW(sceneW: CGFloat) -> CGFloat {
        (sceneW - sideMargin * 2 - brickGap * CGFloat(cols - 1)) / CGFloat(cols)
    }

    static func brickX(col: Int, sceneW: CGFloat) -> CGFloat {
        sideMargin + brickW(sceneW: sceneW) / 2 + CGFloat(col) * (brickW(sceneW: sceneW) + brickGap)
    }

    static func brickY(row: Int, topY: CGFloat) -> CGFloat {
        topY - CGFloat(row) * rowStride
    }

    static func topBrickY(sceneH: CGFloat) -> CGFloat {
        sceneH - hudHeight - brickH / 2 - 8
    }
}

// MARK: - Brick

private final class Brick: SKNode {

    let col: Int
    var row: Int
    var hp: Int { didSet { refreshVisuals() } }
    let color: UIColor

    private let shape: SKShapeNode
    private let hpLabel: SKLabelNode?

    var scoreValue: Int { hp * 10 }

    init(col: Int, row: Int, hp: Int, brickW: CGFloat, color: UIColor) {
        self.col = col; self.row = row; self.hp = hp; self.color = color

        let sz = CGSize(width: brickW, height: Layout.brickH)
        shape = SKShapeNode(rectOf: sz, cornerRadius: 4)

        if hp > 1 {
            let l = SKLabelNode(text: "")
            l.fontName = "AvenirNext-Heavy"; l.fontSize = 10
            l.fontColor = UIColor(white: 1, alpha: 0.85)
            l.verticalAlignmentMode = .center
            hpLabel = l
        } else { hpLabel = nil }

        super.init()
        addChild(shape)
        if let l = hpLabel { addChild(l) }
        name = "brick"

        let body = SKPhysicsBody(rectangleOf: sz)
        body.isDynamic = false; body.friction = 0; body.restitution = 1
        body.categoryBitMask    = Physics.brick
        body.contactTestBitMask = Physics.ball
        body.collisionBitMask   = Physics.ball
        physicsBody = body

        refreshVisuals()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func refreshVisuals() {
        let alpha: CGFloat = min(0.18 + CGFloat(hp) * 0.20, 0.88)
        shape.fillColor   = color.withAlphaComponent(alpha)
        shape.strokeColor = color
        shape.lineWidth   = 1.5
        shape.glowWidth   = CGFloat(min(hp, 4)) * 1.2
        hpLabel?.text     = "\(hp)"
        hpLabel?.isHidden = hp <= 1
    }

    func hitFlash() {
        let savedFill   = shape.fillColor
        let savedStroke = shape.strokeColor
        run(.sequence([
            .run { [weak self] in
                self?.shape.strokeColor = .white
                self?.shape.fillColor   = UIColor(white: 0.95, alpha: 0.7)
            },
            .wait(forDuration: 0.07),
            .run { [weak self] in
                self?.shape.strokeColor = savedStroke
                self?.shape.fillColor   = savedFill
            }
        ]))
    }
}

// MARK: - Game State

private enum GameState { case idle, playing, lifeLost, gameOver }

// MARK: - GameScene

final class GameScene: SKScene, SKPhysicsContactDelegate {

    // MARK: Nodes
    private var ball: SKShapeNode!
    private var paddle: SKNode!

    // MARK: Brick system
    private var rowMap: [Int: [Brick]] = [:]   // rowIndex → living bricks
    private var rowsCleared = 0
    private var shifting    = false

    // MARK: Combo
    private var comboKills    = 0
    private var comboMultiplier: Int { min(comboKills, 5) }
    private var lastShownMultiplier = 1

    // MARK: HUD
    private var scoreValueLabel: SKLabelNode!
    private var bestValueLabel:  SKLabelNode!
    private var livesContainer:  SKNode!
    private var overlay: SKNode?

    // MARK: Ad & Lifecycle callbacks
    weak var adDelegate: GameSceneAdDelegate?
    private var watchAdButton: SKNode?
    var onSceneReady: (() -> Void)?

    // MARK: Game values
    private var score = 0 { didSet { updateHUD() } }
    private var lives = 1
    private var state: GameState = .idle
    private var ballOnPaddle = true

    // MARK: Geometry cache
    private var topBrickY:    CGFloat = 0
    private var cachedBrickW: CGFloat = 0
    private var safeTopInset: CGFloat = 0
    private var safeBottomInset: CGFloat = 0

    // MARK: Physics & Speed
    private var paddleW: CGFloat { min(frame.width * 0.26, 112) }
    private let paddleH: CGFloat = 14
    private let ballR:   CGFloat = 9
    private var speedMultiplier:  CGFloat      = 1.0
    private var elapsedPlayTime:  TimeInterval = 0
    private var lastUpdateTime:   TimeInterval = 0
    private var targetSpeed: CGFloat {
        min((385 + CGFloat(rowsCleared) * 2) * speedMultiplier, 700)
    }

    // MARK: Persistence
    private static let highScoreKey = "blok_highScore_v1"
    private var highScore: Int {
        get { UserDefaults.standard.integer(forKey: Self.highScoreKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.highScoreKey) }
    }

    // MARK: Touch
    private var touchAnchorX:  CGFloat = 0
    private var paddleAnchorX: CGFloat = 0

    // MARK: Color palette
    private let palette: [UIColor] = [
        UIColor(red: 1.00, green: 0.27, blue: 0.27, alpha: 1),
        UIColor(red: 1.00, green: 0.58, blue: 0.12, alpha: 1),
        UIColor(red: 1.00, green: 0.90, blue: 0.12, alpha: 1),
        UIColor(red: 0.22, green: 0.92, blue: 0.32, alpha: 1),
        UIColor(red: 0.22, green: 0.64, blue: 1.00, alpha: 1),
        UIColor(red: 0.76, green: 0.22, blue: 1.00, alpha: 1),
        UIColor(red: 1.00, green: 0.38, blue: 0.76, alpha: 1),
        UIColor(red: 0.12, green: 0.90, blue: 0.86, alpha: 1),
    ]

    // MARK: - Lifecycle

    override func didMove(to view: SKView) {
        UIApplication.shared.isIdleTimerDisabled = true
        cachedBrickW = Layout.brickW(sceneW: frame.width)
        // Set background early so there's no black flash before layout completes
        backgroundColor = UIColor(red: 0.03, green: 0.03, blue: 0.10, alpha: 1)

        // Defer scene setup by one run-loop so safeAreaInsets are fully resolved
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.safeTopInset    = view.safeAreaInsets.top
            self.safeBottomInset = view.safeAreaInsets.bottom
            self.topBrickY    = self.frame.height - Layout.hudHeight - self.safeTopInset
                                - Layout.brickH / 2 - 8
            self.buildWorld()
            self.buildBackground()
            self.buildPaddle()
            self.buildBall()
            self.buildHUD()
            self.dealInitialRows()
            self.showOverlay(.idle, newRecord: false)
            self.onSceneReady?()
        }
    }

    // MARK: - World

    private func buildWorld() {
        physicsWorld.gravity = .zero
        physicsWorld.contactDelegate = self

        let wallPath = CGMutablePath()
        wallPath.move(to: CGPoint(x: 0, y: 0))
        wallPath.addLine(to: CGPoint(x: 0, y: frame.height))
        wallPath.addLine(to: CGPoint(x: frame.width, y: frame.height))
        wallPath.addLine(to: CGPoint(x: frame.width, y: 0))

        let wb = SKPhysicsBody(edgeChainFrom: wallPath)
        wb.friction = 0; wb.restitution = 1
        wb.categoryBitMask  = Physics.wall
        wb.collisionBitMask = Physics.ball
        physicsBody = wb

        let floorNode = SKNode()
        floorNode.position = CGPoint(x: frame.midX, y: -1)
        let fb = SKPhysicsBody(rectangleOf: CGSize(width: frame.width * 2, height: 2))
        fb.isDynamic = false
        fb.categoryBitMask    = Physics.floor
        fb.contactTestBitMask = Physics.ball
        fb.collisionBitMask   = Physics.none
        floorNode.physicsBody = fb
        addChild(floorNode)
    }

    private func buildBackground() {
        backgroundColor = UIColor(red: 0.03, green: 0.03, blue: 0.10, alpha: 1)

        for _ in 0..<90 {
            let r    = CGFloat.random(in: 0.4...2.0)
            let star = SKShapeNode(circleOfRadius: r)
            star.fillColor   = UIColor(white: 1, alpha: CGFloat.random(in: 0.1...0.65))
            star.strokeColor = .clear
            star.position    = CGPoint(x: CGFloat.random(in: 0...frame.width),
                                       y: CGFloat.random(in: 0...frame.height))
            star.zPosition   = -18
            addChild(star)
            star.run(.repeatForever(.sequence([
                .fadeAlpha(to: CGFloat.random(in: 0.05...0.2),  duration: Double.random(in: 0.8...3)),
                .fadeAlpha(to: CGFloat.random(in: 0.4...0.9),   duration: Double.random(in: 0.8...3))
            ])))
        }

        let gridPath = CGMutablePath()
        for i in 0...8 {
            let x = frame.width / 8 * CGFloat(i)
            gridPath.move(to: CGPoint(x: x, y: 0)); gridPath.addLine(to: CGPoint(x: x, y: frame.height))
        }
        for i in 0...14 {
            let y = frame.height / 14 * CGFloat(i)
            gridPath.move(to: CGPoint(x: 0, y: y)); gridPath.addLine(to: CGPoint(x: frame.width, y: y))
        }
        let grid = SKShapeNode(path: gridPath)
        grid.strokeColor = UIColor(white: 1, alpha: 0.025)
        grid.lineWidth   = 0.5
        grid.zPosition   = -15
        addChild(grid)
    }

    // MARK: - Paddle & Ball

    private func buildPaddle() {
        paddle = SKNode()
        paddle.position  = CGPoint(x: frame.midX, y: Layout.paddleY(safeBottomInset: safeBottomInset))
        paddle.zPosition = 5
        let w = paddleW

        let aura = SKShapeNode(ellipseOf: CGSize(width: w + 16, height: 24))
        aura.fillColor   = UIColor(red: 0.1, green: 0.5, blue: 1.0, alpha: 0.10)
        aura.strokeColor = .clear
        paddle.addChild(aura)

        let bar = SKShapeNode(rectOf: CGSize(width: w, height: paddleH), cornerRadius: paddleH / 2)
        bar.fillColor   = UIColor(red: 0.12, green: 0.68, blue: 1.0, alpha: 1)
        bar.strokeColor = UIColor(red: 0.60, green: 0.90, blue: 1.0, alpha: 1)
        bar.lineWidth   = 1.5
        bar.glowWidth   = 7
        paddle.addChild(bar)

        let shine = SKShapeNode(rectOf: CGSize(width: w * 0.52, height: 4), cornerRadius: 2)
        shine.fillColor   = UIColor(white: 1, alpha: 0.42)
        shine.strokeColor = .clear
        shine.position    = CGPoint(x: 0, y: paddleH * 0.22)
        paddle.addChild(shine)

        let pb = SKPhysicsBody(rectangleOf: CGSize(width: w, height: paddleH))
        pb.isDynamic = false; pb.friction = 0; pb.restitution = 1
        pb.categoryBitMask    = Physics.paddle
        pb.contactTestBitMask = Physics.ball
        pb.collisionBitMask   = Physics.ball
        paddle.physicsBody = pb
        addChild(paddle)
    }

    private func buildBall() {
        ball = SKShapeNode(circleOfRadius: ballR)
        ball.fillColor   = UIColor(red: 1.0, green: 0.90, blue: 0.26, alpha: 1)
        ball.strokeColor = UIColor(red: 1.0, green: 0.97, blue: 0.66, alpha: 1)
        ball.lineWidth   = 1.5
        ball.glowWidth   = 10
        ball.zPosition   = 10

        let bb = SKPhysicsBody(circleOfRadius: ballR)
        bb.isDynamic = true; bb.friction = 0; bb.restitution = 1
        bb.linearDamping = 0; bb.angularDamping = 0; bb.allowsRotation = false
        bb.categoryBitMask    = Physics.ball
        bb.contactTestBitMask = Physics.brick | Physics.floor | Physics.paddle
        bb.collisionBitMask   = Physics.wall  | Physics.paddle | Physics.brick
        ball.physicsBody = bb
        snapBall()
        addChild(ball)
    }

    // MARK: - HUD

    private func buildHUD() {
        let hudBg = SKSpriteNode(color: UIColor(red: 0.02, green: 0.02, blue: 0.10, alpha: 0.90),
                                  size: CGSize(width: frame.width, height: Layout.hudHeight + safeTopInset))
        hudBg.anchorPoint = CGPoint(x: 0.5, y: 1)
        hudBg.position    = CGPoint(x: frame.midX, y: frame.height)
        hudBg.zPosition   = 18
        addChild(hudBg)

        let divider = SKSpriteNode(color: UIColor(white: 1, alpha: 0.08),
                                    size: CGSize(width: frame.width, height: 1))
        divider.position  = CGPoint(x: frame.midX, y: frame.height - Layout.hudHeight - safeTopInset)
        divider.zPosition = 19
        addChild(divider)

        func caption(_ text: String, _ color: UIColor) -> SKLabelNode {
            let l = SKLabelNode(text: text)
            l.fontName = "AvenirNext-Medium"; l.fontSize = 10
            l.fontColor = color; l.verticalAlignmentMode = .center
            return l
        }
        func bigValue(color: UIColor) -> SKLabelNode {
            let l = SKLabelNode(text: "0")
            l.fontName = "AvenirNext-Heavy"; l.fontSize = 26
            l.fontColor = color; l.verticalAlignmentMode = .center
            return l
        }

        let s = safeTopInset   // shorthand

        // Left — EN İYİ (best score)
        let bestCap = caption("EN İYİ", UIColor(red: 1, green: 0.80, blue: 0.25, alpha: 0.85))
        bestCap.horizontalAlignmentMode = .left
        bestCap.position  = CGPoint(x: 18, y: frame.height - s - 22)
        bestCap.zPosition = 20
        addChild(bestCap)

        bestValueLabel = bigValue(color: UIColor(red: 1, green: 0.86, blue: 0.40, alpha: 1))
        bestValueLabel.horizontalAlignmentMode = .left
        bestValueLabel.position  = CGPoint(x: 18, y: frame.height - s - 50)
        bestValueLabel.zPosition = 20
        addChild(bestValueLabel)

        // Center — SKOR (current score, slightly larger)
        let scoreCap = caption("SKOR", UIColor(white: 0.5, alpha: 1))
        scoreCap.horizontalAlignmentMode = .center
        scoreCap.position  = CGPoint(x: frame.midX, y: frame.height - s - 20)
        scoreCap.zPosition = 20
        addChild(scoreCap)

        scoreValueLabel = SKLabelNode(text: "0")
        scoreValueLabel.fontName  = "AvenirNext-Heavy"
        scoreValueLabel.fontSize  = 30
        scoreValueLabel.fontColor = .white
        scoreValueLabel.horizontalAlignmentMode = .center
        scoreValueLabel.verticalAlignmentMode   = .center
        scoreValueLabel.position  = CGPoint(x: frame.midX, y: frame.height - s - 50)
        scoreValueLabel.zPosition = 20
        addChild(scoreValueLabel)

        // Right — Lives
        livesContainer = SKNode()
        livesContainer.position  = CGPoint(x: frame.width - 18, y: frame.height - s - 38)
        livesContainer.zPosition = 20
        addChild(livesContainer)

        updateHUD()
    }

    private func updateHUD() {
        scoreValueLabel?.text = "\(score)"

        let displayed = max(score, highScore)
        bestValueLabel?.text = "\(displayed)"
        bestValueLabel?.fontColor = (score > 0 && score >= highScore)
            ? UIColor(red: 0.30, green: 1.00, blue: 0.50, alpha: 1)
            : UIColor(red: 1.00, green: 0.86, blue: 0.40, alpha: 1)

        livesContainer?.removeAllChildren()
        let count   = max(0, lives)
        let spacing: CGFloat = 24
        // Right-aligned: rightmost heart at x=0, rest extend leftward
        for i in 0..<count {
            let heart = SKLabelNode(text: "♥")
            heart.fontName  = "AvenirNext-Heavy"; heart.fontSize = 20
            heart.fontColor = UIColor(red: 1, green: 0.33, blue: 0.45, alpha: 1)
            heart.verticalAlignmentMode = .center
            heart.position = CGPoint(x: -CGFloat(count - 1 - i) * spacing, y: 0)
            livesContainer?.addChild(heart)
        }
    }

    // MARK: - Brick rows

    private func dealInitialRows() {
        rowMap.removeAll()
        rowsCleared = 0
        for r in 0..<5 { spawnRow(at: r, animated: false) }
    }

    private func randomBrickHp(base: Int) -> Int {
        let r = Int.random(in: 0..<100)
        if r < 20 { return base * 3 }   // 20% chance: 3× HP
        if r < 45 { return base * 2 }   // 25% chance: 2× HP
        return base                       // 55% normal
    }

    private func spawnRow(at rowIndex: Int, animated: Bool = true) {
        let baseHp = max(1, 1 + rowsCleared / 6)
        let color  = palette[(rowsCleared + rowIndex) % palette.count]
        let y      = Layout.brickY(row: rowIndex, topY: topBrickY)
        var newRow: [Brick] = []

        for col in 0..<Layout.cols {
            let hp    = randomBrickHp(base: baseHp)
            let brick = Brick(col: col, row: rowIndex, hp: hp, brickW: cachedBrickW, color: color)
            let x     = Layout.brickX(col: col, sceneW: frame.width)

            if animated {
                brick.position = CGPoint(x: x, y: y + 30)
                brick.alpha    = 0
                addChild(brick)
                let delay = Double(col) * 0.018
                brick.run(.sequence([
                    .wait(forDuration: delay),
                    .group([.fadeIn(withDuration: 0.18),
                             .moveBy(x: 0, y: -30, duration: 0.18)])
                ]))
            } else {
                brick.position = CGPoint(x: x, y: y)
                addChild(brick)
            }
            newRow.append(brick)
        }
        rowMap[rowIndex] = newRow
    }

    private func shiftDownAndSpawn() {
        guard !shifting else { return }
        shifting = true

        let duration = 0.26
        let moveDown = SKAction.moveBy(x: 0, y: -Layout.rowStride, duration: duration)
        moveDown.timingMode = .easeInEaseOut

        var shifted: [Int: [Brick]] = [:]
        for (oldRow, bricks) in rowMap {
            let newRow = oldRow + 1
            for b in bricks { b.row = newRow; b.run(moveDown) }
            shifted[newRow] = bricks
        }
        rowMap = shifted
        rowsCleared += 1

        run(.wait(forDuration: duration + 0.06)) { [weak self] in
            guard let self else { return }
            self.spawnRow(at: 0)
            self.shifting = false
        }
    }

    // MARK: - Overlays

    private func showOverlay(_ gs: GameState, newRecord: Bool) {
        dismissOverlay()
        guard gs != .playing else { return }

        let node = SKNode()
        node.zPosition = 50

        switch gs {
        case .idle:      buildIdleCard(in: node)
        case .lifeLost:  buildLifeLostCard(in: node)
        case .gameOver:  buildGameOverCard(in: node, newRecord: newRecord)
        case .playing:   break
        }

        node.alpha = 0; node.setScale(0.88)
        node.run(.group([.fadeIn(withDuration: 0.22), .scale(to: 1, duration: 0.22)]))
        addChild(node)
        overlay = node
    }

    private func dismissOverlay() {
        overlay?.run(.sequence([.fadeOut(withDuration: 0.15), .removeFromParent()]))
        overlay = nil
    }

    private func card(height: CGFloat) -> SKShapeNode {
        let c = SKShapeNode(rectOf: CGSize(width: frame.width - 36, height: height), cornerRadius: 20)
        c.fillColor   = UIColor(red: 0.04, green: 0.04, blue: 0.16, alpha: 0.95)
        c.strokeColor = UIColor(white: 1, alpha: 0.12)
        c.lineWidth   = 1
        c.position    = CGPoint(x: frame.midX, y: frame.midY + 10)
        return c
    }

    private func lbl(_ text: String, size: CGFloat, color: UIColor,
                      bold: Bool = true, x: CGFloat, y: CGFloat) -> SKLabelNode {
        let l = SKLabelNode(text: text)
        l.fontName  = bold ? "AvenirNext-Heavy" : "AvenirNext-Medium"
        l.fontSize  = size; l.fontColor = color
        l.horizontalAlignmentMode = .center
        l.verticalAlignmentMode   = .center
        l.position = CGPoint(x: x, y: y)
        return l
    }

    private func buildIdleCard(in node: SKNode) {
        node.addChild(card(height: 155))
        node.addChild(lbl("Block Breaker", size: 30,
                           color: UIColor(red: 0.35, green: 0.90, blue: 1.0, alpha: 1),
                           x: frame.midX, y: frame.midY + 36))
        let sub = lbl("Başlatmak için ekrana dokun", size: 15,
                       color: UIColor(white: 0.75, alpha: 1), bold: false,
                       x: frame.midX, y: frame.midY - 8)
        sub.run(.repeatForever(.sequence([.fadeAlpha(to: 0.25, duration: 0.8),
                                           .fadeAlpha(to: 1.0,  duration: 0.8)])))
        node.addChild(sub)
    }

    private func buildLifeLostCard(in node: SKNode) {
        node.addChild(card(height: 155))
        node.addChild(lbl("CAN KAYBEDİLDİ", size: 24,
                           color: UIColor(red: 1, green: 0.35, blue: 0.35, alpha: 1),
                           x: frame.midX, y: frame.midY + 36))
        let sub = lbl("Devam etmek için dokun  (\(lives) can kaldı)", size: 14,
                       color: UIColor(white: 0.75, alpha: 1), bold: false,
                       x: frame.midX, y: frame.midY - 8)
        sub.run(.repeatForever(.sequence([.fadeAlpha(to: 0.25, duration: 0.75),
                                           .fadeAlpha(to: 1.0,  duration: 0.75)])))
        node.addChild(sub)
    }

    private func buildGameOverCard(in node: SKNode, newRecord: Bool) {
        let c = SKShapeNode(rectOf: CGSize(width: frame.width - 36, height: 270), cornerRadius: 20)
        c.fillColor   = UIColor(red: 0.04, green: 0.04, blue: 0.16, alpha: 0.95)
        c.strokeColor = UIColor(white: 1, alpha: 0.12)
        c.lineWidth   = 1
        c.position    = CGPoint(x: frame.midX, y: frame.midY + 10)
        node.addChild(c)

        node.addChild(lbl("OYUN BİTTİ", size: 28,
                           color: UIColor(red: 1, green: 0.30, blue: 0.30, alpha: 1),
                           x: frame.midX, y: frame.midY + 98))

        if newRecord {
            let rec = lbl("🏆  YENİ REKOR!", size: 14,
                           color: UIColor(red: 1, green: 0.85, blue: 0.20, alpha: 1),
                           x: frame.midX, y: frame.midY + 70)
            rec.run(.repeatForever(.sequence([.scale(to: 1.06, duration: 0.5),
                                               .scale(to: 1.00, duration: 0.5)])))
            node.addChild(rec)
        }

        let scoreY: CGFloat = newRecord ? frame.midY + 44 : frame.midY + 60
        node.addChild(lbl("SKOR     \(score)", size: 22, color: .white,
                           x: frame.midX, y: scoreY))
        node.addChild(lbl("EN İYİ  \(max(score, highScore))", size: 17,
                           color: UIColor(red: 1, green: 0.86, blue: 0.40, alpha: 1),
                           bold: false, x: frame.midX, y: scoreY - 28))

        // Watch-ad button
        let adBtn = SKShapeNode(rectOf: CGSize(width: frame.width - 80, height: 44), cornerRadius: 12)
        adBtn.fillColor   = UIColor(red: 0.08, green: 0.72, blue: 0.34, alpha: 1)
        adBtn.strokeColor = UIColor(white: 1, alpha: 0.18)
        adBtn.lineWidth   = 1
        adBtn.position    = CGPoint(x: frame.midX, y: frame.midY - 20)
        adBtn.name        = "watchAdButton"
        let adLbl         = SKLabelNode(text: "▶  Reklam İzle  +1 Can")
        adLbl.fontName    = "AvenirNext-Heavy"
        adLbl.fontSize    = 15
        adLbl.fontColor   = .white
        adLbl.verticalAlignmentMode   = .center
        adLbl.horizontalAlignmentMode = .center
        adLbl.name        = "watchAdButton"
        adBtn.addChild(adLbl)
        node.addChild(adBtn)
        watchAdButton = adBtn

        let sub = lbl("Yeniden oynamak için dokun", size: 13,
                       color: UIColor(white: 0.60, alpha: 1), bold: false,
                       x: frame.midX, y: frame.midY - 100)
        sub.run(.repeatForever(.sequence([.fadeAlpha(to: 0.25, duration: 0.8),
                                           .fadeAlpha(to: 1.0,  duration: 0.8)])))
        node.addChild(sub)
    }

    // MARK: - Touch

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        touchAnchorX  = touch.location(in: self).x
        paddleAnchorX = paddle.position.x

        switch state {
        case .idle, .lifeLost:
            if ballOnPaddle { launch() }
        case .gameOver:
            let loc = touch.location(in: self)
            if nodes(at: loc).contains(where: { $0.name == "watchAdButton" }) {
                adDelegate?.requestRewardedAd()
            } else {
                startNewGame()
            }
        case .playing:
            break
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let delta = touch.location(in: self).x - touchAnchorX
        let half  = paddleW / 2
        paddle.position.x = max(half, min(frame.width - half, paddleAnchorX + delta))
        if ballOnPaddle { ball.position.x = paddle.position.x }
    }

    private func launch() {
        guard ballOnPaddle else { return }
        ballOnPaddle = false
        state = .playing
        dismissOverlay()
        let angle = CGFloat.random(in: 52...128) * .pi / 180
        let spd   = targetSpeed
        ball.physicsBody?.velocity = CGVector(dx: cos(angle) * spd, dy: sin(angle) * spd)
        impact(.medium)
    }

    // MARK: - Physics contacts

    func didBegin(_ contact: SKPhysicsContact) {
        let combo = contact.bodyA.categoryBitMask | contact.bodyB.categoryBitMask

        if combo == Physics.ball | Physics.brick {
            let bBody = contact.bodyA.categoryBitMask == Physics.brick ? contact.bodyA : contact.bodyB
            if let brick = bBody.node as? Brick, brick.parent != nil {
                onBrickHit(brick)
            }
        } else if combo == Physics.ball | Physics.floor {
            onFloor()
        } else if combo == Physics.ball | Physics.paddle {
            onPaddleHit()
        }
    }

    private func onBrickHit(_ brick: Brick) {
        // Capture score value BEFORE decrementing hp (scoreValue = hp * 10)
        let basePoints = brick.scoreValue
        brick.hp -= 1
        brick.hitFlash()
        impact(.light)

        if brick.hp > 0 { return }

        // Brick destroyed — apply combo multiplier
        comboKills += 1
        let mult    = comboMultiplier
        let pts     = basePoints * mult
        score      += pts

        if mult > lastShownMultiplier {
            lastShownMultiplier = mult
            showComboPopup(mult, at: brick.position)
        }

        burst(at: brick.position, color: brick.color)
        if mult > 1 { showPointsPopup(pts, at: brick.position) }

        let rowIdx = brick.row
        brick.removeFromParent()
        rowMap[rowIdx]?.removeAll { $0 === brick }

        let rowEmpty = rowMap[rowIdx]?.isEmpty ?? true
        if rowEmpty {
            rowMap.removeValue(forKey: rowIdx)
            shiftDownAndSpawn()
        }
    }

    private func showComboPopup(_ mult: Int, at pos: CGPoint) {
        let label = SKLabelNode(text: "\(mult)×  COMBO!")
        label.fontName  = "AvenirNext-Heavy"
        label.fontSize  = 22
        label.fontColor = UIColor(red: 1, green: 0.85, blue: 0.15, alpha: 1)
        label.horizontalAlignmentMode = .center
        label.verticalAlignmentMode   = .center
        label.position  = CGPoint(x: frame.midX, y: frame.midY + 60)
        label.zPosition = 35
        label.setScale(0.6)
        addChild(label)

        label.run(.sequence([
            .group([.scale(to: 1.15, duration: 0.18),
                     .fadeIn(withDuration: 0.12)]),
            .scale(to: 1.0, duration: 0.1),
            .wait(forDuration: 0.55),
            .group([.moveBy(x: 0, y: 20, duration: 0.35),
                     .fadeOut(withDuration: 0.35)]),
            .removeFromParent()
        ]))
    }

    private func showPointsPopup(_ pts: Int, at pos: CGPoint) {
        let label = SKLabelNode(text: "+\(pts)")
        label.fontName  = "AvenirNext-Heavy"
        label.fontSize  = 14
        label.fontColor = UIColor(red: 1, green: 0.92, blue: 0.3, alpha: 1)
        label.horizontalAlignmentMode = .center
        label.verticalAlignmentMode   = .center
        label.position  = pos
        label.zPosition = 12
        addChild(label)

        label.run(.sequence([
            .group([.moveBy(x: 0, y: 40, duration: 0.5),
                     .sequence([.wait(forDuration: 0.2),
                                 .fadeOut(withDuration: 0.3)])]),
            .removeFromParent()
        ]))
    }

    private func onFloor() {
        guard state == .playing else { return }
        lives -= 1
        comboKills          = 0
        lastShownMultiplier = 1
        impact(.heavy)
        flashScreen(UIColor(red: 1, green: 0.06, blue: 0.06, alpha: 0.35))
        updateHUD()

        if lives <= 0 {
            let isNew = score > highScore
            if isNew { highScore = score }
            state = .gameOver
            ball.physicsBody?.velocity = .zero
            showOverlay(.gameOver, newRecord: isNew)
        } else {
            state = .lifeLost
            snapBall()
            showOverlay(.lifeLost, newRecord: false)
        }
    }

    private func onPaddleHit() {
        guard let vel = ball.physicsBody?.velocity else { return }
        let speed  = hypot(vel.dx, vel.dy)
        let offset = (ball.position.x - paddle.position.x) / (paddleW / 2)
        let angle  = CGFloat(90 + offset * 55) * .pi / 180
        ball.physicsBody?.velocity = CGVector(dx: cos(angle) * speed,
                                               dy: abs(sin(angle) * speed))
        // Reset combo on paddle touch
        comboKills          = 0
        lastShownMultiplier = 1
    }

    private func startNewGame() {
        if score > highScore { highScore = score }
        score = 0; lives = 1
        state = .idle
        shifting            = false
        comboKills          = 0
        lastShownMultiplier = 1
        speedMultiplier     = 1.0
        elapsedPlayTime     = 0
        lastUpdateTime      = 0
        watchAdButton       = nil

        dismissOverlay()
        rowMap.values.flatMap { $0 }.forEach { $0.removeFromParent() }
        rowMap.removeAll()

        updateHUD()
        snapBall()
        dealInitialRows()
        showOverlay(.idle, newRecord: false)
    }

    // MARK: - Helpers

    private func snapBall() {
        ballOnPaddle = true
        ball.physicsBody?.velocity = .zero
        ball.position = CGPoint(x: paddle.position.x,
                                 y: paddle.position.y + paddleH / 2 + ballR + 1)
    }

    private func burst(at pos: CGPoint, color: UIColor) {
        for _ in 0..<12 {
            let dot = SKShapeNode(circleOfRadius: CGFloat.random(in: 2...5))
            dot.fillColor = color; dot.strokeColor = .clear
            dot.position  = pos;   dot.zPosition   = 8
            addChild(dot)

            let angle = CGFloat.random(in: 0...(2 * .pi))
            let dist  = CGFloat.random(in: 30...100)
            let move  = SKAction.moveBy(x: cos(angle) * dist, y: sin(angle) * dist, duration: 0.4)
            move.timingMode = .easeOut

            dot.run(.sequence([
                .group([move, .sequence([.wait(forDuration: 0.15),
                                         .fadeOut(withDuration: 0.25)])]),
                .removeFromParent()
            ]))
        }
    }

    private func flashScreen(_ color: UIColor) {
        let flash = SKSpriteNode(color: color, size: frame.size)
        flash.position  = CGPoint(x: frame.midX, y: frame.midY)
        flash.zPosition = 40
        addChild(flash)
        flash.run(.sequence([.fadeOut(withDuration: 0.4), .removeFromParent()]))
    }

    private func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    // MARK: - Update

    override func update(_ currentTime: TimeInterval) {
        guard state == .playing, !ballOnPaddle,
              let vel = ball.physicsBody?.velocity else {
            lastUpdateTime = 0
            return
        }

        // Track elapsed play time (only while ball is live)
        if lastUpdateTime > 0 {
            let dt = currentTime - lastUpdateTime
            elapsedPlayTime += dt

            // Speed boost every 60 seconds
            let minutesPassed = Int(elapsedPlayTime / 60.0)
            let expectedMultiplier = 1.0 + CGFloat(minutesPassed) * 0.25
            if expectedMultiplier > speedMultiplier {
                speedMultiplier = expectedMultiplier
                showSpeedUpPopup()
                // Immediately apply new speed to the ball
                let currentSpeed = hypot(vel.dx, vel.dy)
                if currentSpeed > 5 {
                    let newTarget = targetSpeed
                    let s = newTarget / currentSpeed
                    ball.physicsBody?.velocity = CGVector(dx: vel.dx * s, dy: vel.dy * s)
                }
            }
        }
        lastUpdateTime = currentTime

        // Ball trail
        if Int.random(in: 0...1) == 0 {
            let ghost = SKShapeNode(circleOfRadius: ballR * 0.55)
            ghost.fillColor   = UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 0.22)
            ghost.strokeColor = .clear
            ghost.position    = ball.position
            ghost.zPosition   = 9
            addChild(ghost)
            let fade = SKAction.fadeOut(withDuration: 0.18)
            fade.timingMode = .easeIn
            ghost.run(.sequence([fade, .removeFromParent()]))
        }

        // Speed regulation
        let speed = hypot(vel.dx, vel.dy)
        guard speed > 5 else { return }

        let target = targetSpeed
        if abs(speed - target) > 30 {
            let s = target / speed
            ball.physicsBody?.velocity = CGVector(dx: vel.dx * s, dy: vel.dy * s)
        }

        // Prevent horizontal deadlock
        if abs(vel.dy) < 28 {
            let signY: CGFloat = vel.dy >= 0 ? 1 : -1
            let dy = signY * 32
            let dx = sqrt(max(0, speed * speed - dy * dy)) * (vel.dx >= 0 ? 1 : -1)
            ball.physicsBody?.velocity = CGVector(dx: dx, dy: dy)
        }
    }

    // Called by GameViewController after rewarded ad completes
    func resumeAfterReward() {
        lives = 1
        updateHUD()
        snapBall()
        watchAdButton = nil
        state = .lifeLost
        dismissOverlay()
        showOverlay(.lifeLost, newRecord: false)
    }

    // Called by GameViewController when ad is not loaded yet
    func showAdNotAvailable() {
        let toast = SKLabelNode(text: "Reklam henüz yükleniyor, lütfen bekle…")
        toast.fontName  = "AvenirNext-Medium"
        toast.fontSize  = 13
        toast.fontColor = UIColor(white: 0.9, alpha: 1)
        toast.position  = CGPoint(x: frame.midX, y: frame.midY - 130)
        toast.zPosition = 60
        toast.alpha     = 0
        addChild(toast)
        toast.run(.sequence([
            .fadeIn(withDuration: 0.18),
            .wait(forDuration: 2.0),
            .fadeOut(withDuration: 0.3),
            .removeFromParent()
        ]))
    }

    private func showSpeedUpPopup() {
        let pct = Int((speedMultiplier - 1.0) * 100)
        let label = SKLabelNode(text: "HIZ +\(pct)%")
        label.fontName     = "AvenirNext-Heavy"
        label.fontSize     = 22
        label.fontColor    = UIColor(red: 1.0, green: 0.55, blue: 0.1, alpha: 1)
        label.position     = CGPoint(x: frame.midX, y: frame.midY + 60)
        label.zPosition    = 50
        label.alpha        = 0
        addChild(label)

        label.run(.sequence([
            .group([
                .fadeIn(withDuration: 0.15),
                .scale(to: 1.3, duration: 0.15)
            ]),
            .wait(forDuration: 0.7),
            .group([
                .fadeOut(withDuration: 0.35),
                .moveBy(x: 0, y: 30, duration: 0.35)
            ]),
            .removeFromParent()
        ]))

        impact(.heavy)
    }
}
