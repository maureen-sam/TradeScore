;; title: TradeScore
;; version: 1.0.0
;; summary: Trading behavior reputation contract with time-decay scoring
;; description: Tracks transaction volume, win rates, and slippage patterns for active traders

;; =============================================
;; CONSTANTS
;; =============================================

;; Contract owner
(define-constant CONTRACT_OWNER tx-sender)

;; Error codes
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_TRADER_NOT_FOUND (err u101))
(define-constant ERR_INVALID_AMOUNT (err u102))
(define-constant ERR_ALREADY_REGISTERED (err u103))
(define-constant ERR_INVALID_SLIPPAGE (err u104))
(define-constant ERR_ORACLE_NOT_SET (err u105))
(define-constant ERR_INVALID_SCORE (err u106))

;; Scoring constants
(define-constant SCORE_PRECISION u1000000) ;; 6 decimal places for precision
(define-constant MAX_SCORE u100000000) ;; 100.0 with precision
(define-constant BASE_SCORE u50000000) ;; Starting score of 50.0
(define-constant DECAY_FACTOR u950000) ;; 0.95 decay per period (5% decay)
(define-constant DECAY_PERIOD u144) ;; ~1 day in blocks (10 min avg block time)

;; Weight factors for score calculation (must sum to 1000000)
(define-constant VOLUME_WEIGHT u300000) ;; 30%
(define-constant WIN_RATE_WEIGHT u400000) ;; 40%
(define-constant SLIPPAGE_WEIGHT u300000) ;; 30%

;; Slippage thresholds (in basis points, 100 = 1%)
(define-constant EXCELLENT_SLIPPAGE u50) ;; < 0.5%
(define-constant GOOD_SLIPPAGE u100) ;; < 1%
(define-constant ACCEPTABLE_SLIPPAGE u200) ;; < 2%

;; Volume tiers for scoring
(define-constant TIER1_VOLUME u1000000000) ;; 1000 STX
(define-constant TIER2_VOLUME u10000000000) ;; 10000 STX
(define-constant TIER3_VOLUME u100000000000) ;; 100000 STX

;; =============================================
;; DATA VARIABLES
;; =============================================

;; Oracle address for price feeds (optional integration)
(define-data-var oracle-address (optional principal) none)

;; Total registered traders
(define-data-var total-traders uint u0)

;; Global statistics
(define-data-var total-volume uint u0)
(define-data-var total-trades uint u0)

;; =============================================
;; DATA MAPS
;; =============================================

;; Main trader profile
(define-map traders
    principal
    {
        registered-at: uint,
        last-active: uint,
        total-volume: uint,
        total-trades: uint,
        winning-trades: uint,
        total-slippage-bps: uint, ;; Cumulative slippage in basis points
        raw-score: uint,
        decay-adjusted-score: uint,
        last-decay-block: uint,
        tier: uint
    }
)

;; Trade history (last N trades stored as rolling index)
(define-map trade-records
    { trader: principal, index: uint }
    {
        block-height: uint,
        volume: uint,
        is-win: bool,
        slippage-bps: uint,
        trade-type: (string-ascii 10) ;; "buy", "sell", "swap"
    }
)

;; Trader's current trade index (for rolling storage)
(define-map trader-trade-index principal uint)

;; Authorized reporters (can submit trade data)
(define-map authorized-reporters principal bool)

;; Score history snapshots
(define-map score-snapshots
    { trader: principal, block: uint }
    { score: uint, volume: uint, win-rate: uint }
)

;; =============================================
;; AUTHORIZATION
;; =============================================

(define-private (is-owner)
    (is-eq tx-sender CONTRACT_OWNER)
)

(define-private (is-authorized-reporter)
    (or
        (is-owner)
        (default-to false (map-get? authorized-reporters tx-sender))
    )
)

;; =============================================
;; ADMIN FUNCTIONS
;; =============================================

;; Add an authorized reporter
(define-public (add-reporter (reporter principal))
    (begin
        (asserts! (is-owner) ERR_UNAUTHORIZED)
        (map-set authorized-reporters reporter true)
        (ok true)
    )
)

;; Remove an authorized reporter
(define-public (remove-reporter (reporter principal))
    (begin
        (asserts! (is-owner) ERR_UNAUTHORIZED)
        (map-delete authorized-reporters reporter)
        (ok true)
    )
)

;; Set oracle address
(define-public (set-oracle (oracle principal))
    (begin
        (asserts! (is-owner) ERR_UNAUTHORIZED)
        (var-set oracle-address (some oracle))
        (ok true)
    )
)

;; =============================================
;; CORE FUNCTIONS
;; =============================================

;; Register a new trader
(define-public (register-trader)
    (let
        (
            (trader tx-sender)
            (current-block stacks-block-height)
        )
        (asserts! (is-none (map-get? traders trader)) ERR_ALREADY_REGISTERED)
        (map-set traders trader {
            registered-at: current-block,
            last-active: current-block,
            total-volume: u0,
            total-trades: u0,
            winning-trades: u0,
            total-slippage-bps: u0,
            raw-score: BASE_SCORE,
            decay-adjusted-score: BASE_SCORE,
            last-decay-block: current-block,
            tier: u0
        })
        (map-set trader-trade-index trader u0)
        (var-set total-traders (+ (var-get total-traders) u1))
        (ok true)
    )
)

;; Record a trade for a trader (called by authorized reporters or self)
(define-public (record-trade
    (trader principal)
    (volume uint)
    (is-win bool)
    (slippage-bps uint)
    (trade-type (string-ascii 10)))
    (let
        (
            (trader-data (unwrap! (map-get? traders trader) ERR_TRADER_NOT_FOUND))
            (current-block stacks-block-height)
            (trade-index (default-to u0 (map-get? trader-trade-index trader)))
            (new-index (mod (+ trade-index u1) u100)) ;; Rolling 100 trades
        )
        ;; Only authorized reporters or the trader themselves can record
        (asserts! (or (is-authorized-reporter) (is-eq tx-sender trader)) ERR_UNAUTHORIZED)
        (asserts! (> volume u0) ERR_INVALID_AMOUNT)
        (asserts! (<= slippage-bps u10000) ERR_INVALID_SLIPPAGE) ;; Max 100%

        ;; Store trade record
        (map-set trade-records
            { trader: trader, index: new-index }
            {
                block-height: current-block,
                volume: volume,
                is-win: is-win,
                slippage-bps: slippage-bps,
                trade-type: trade-type
            }
        )

        ;; Update trade index
        (map-set trader-trade-index trader new-index)

        ;; Update trader stats
        (let
            (
                (new-volume (+ (get total-volume trader-data) volume))
                (new-trades (+ (get total-trades trader-data) u1))
                (new-wins (if is-win
                    (+ (get winning-trades trader-data) u1)
                    (get winning-trades trader-data)))
                (new-slippage (+ (get total-slippage-bps trader-data) slippage-bps))
                (new-tier (calculate-tier new-volume))
            )
            ;; Update global stats
            (var-set total-volume (+ (var-get total-volume) volume))
            (var-set total-trades (+ (var-get total-trades) u1))

            ;; Calculate new scores
            (let
                (
                    (volume-score (calculate-volume-score new-volume))
                    (win-rate-score (calculate-win-rate-score new-wins new-trades))
                    (slippage-score (calculate-slippage-score new-slippage new-trades))
                    (raw-score (calculate-composite-score volume-score win-rate-score slippage-score))
                    (decayed-score (apply-time-decay raw-score (get last-decay-block trader-data) current-block))
                )
                ;; Update trader map
                (map-set traders trader (merge trader-data {
                    last-active: current-block,
                    total-volume: new-volume,
                    total-trades: new-trades,
                    winning-trades: new-wins,
                    total-slippage-bps: new-slippage,
                    raw-score: raw-score,
                    decay-adjusted-score: decayed-score,
                    last-decay-block: current-block,
                    tier: new-tier
                }))

                (ok {
                    raw-score: raw-score,
                    decayed-score: decayed-score,
                    tier: new-tier
                })
            )
        )
    )
)

;; Batch record multiple trades
(define-public (record-trades-batch
    (trader principal)
    (trades (list 10 { volume: uint, is-win: bool, slippage-bps: uint, trade-type: (string-ascii 10) })))
    (begin
        (asserts! (or (is-authorized-reporter) (is-eq tx-sender trader)) ERR_UNAUTHORIZED)
        (fold record-trade-item trades { trader: trader, result: (ok true) })
        (ok true)
    )
)

;; Helper for batch recording
(define-private (record-trade-item
    (trade { volume: uint, is-win: bool, slippage-bps: uint, trade-type: (string-ascii 10) })
    (acc { trader: principal, result: (response bool uint) }))
    (let
        (
            (trader (get trader acc))
        )
        (match (record-trade trader (get volume trade) (get is-win trade) (get slippage-bps trade) (get trade-type trade))
            success { trader: trader, result: (ok true) }
            error { trader: trader, result: (err error) }
        )
    )
)

;; Refresh decay calculation for a trader
(define-public (refresh-decay (trader principal))
    (let
        (
            (trader-data (unwrap! (map-get? traders trader) ERR_TRADER_NOT_FOUND))
            (current-block stacks-block-height)
            (decayed-score (apply-time-decay
                (get raw-score trader-data)
                (get last-decay-block trader-data)
                current-block))
        )
        (map-set traders trader (merge trader-data {
            decay-adjusted-score: decayed-score,
            last-decay-block: current-block
        }))
        (ok decayed-score)
    )
)

;; =============================================
;; SCORING CALCULATIONS
;; =============================================

;; Calculate volume tier
(define-private (calculate-tier (volume uint))
    (if (>= volume TIER3_VOLUME)
        u3
        (if (>= volume TIER2_VOLUME)
            u2
            (if (>= volume TIER1_VOLUME)
                u1
                u0
            )
        )
    )
)

;; Calculate volume score (0-100 scaled by precision)
(define-private (calculate-volume-score (volume uint))
    (let
        (
            (tier (calculate-tier volume))
        )
        ;; Score based on tier with interpolation within tier
        (if (is-eq tier u3)
            MAX_SCORE
            (if (is-eq tier u2)
                (+ u75000000 (/ (* (- volume TIER2_VOLUME) u25000000) (- TIER3_VOLUME TIER2_VOLUME)))
                (if (is-eq tier u1)
                    (+ u50000000 (/ (* (- volume TIER1_VOLUME) u25000000) (- TIER2_VOLUME TIER1_VOLUME)))
                    (/ (* volume u50000000) TIER1_VOLUME)
                )
            )
        )
    )
)

;; Calculate win rate score
(define-private (calculate-win-rate-score (wins uint) (total uint))
    (if (is-eq total u0)
        BASE_SCORE
        (/ (* wins MAX_SCORE) total)
    )
)

;; Calculate slippage score (lower slippage = higher score)
(define-private (calculate-slippage-score (cumulative-slippage uint) (trade-count uint))
    (if (is-eq trade-count u0)
        BASE_SCORE
        (let
            (
                (avg-slippage (/ cumulative-slippage trade-count))
            )
            ;; Score inversely proportional to slippage
            (if (<= avg-slippage EXCELLENT_SLIPPAGE)
                MAX_SCORE
                (if (<= avg-slippage GOOD_SLIPPAGE)
                    u85000000
                    (if (<= avg-slippage ACCEPTABLE_SLIPPAGE)
                        u70000000
                        ;; Linear decrease for higher slippage
                        (if (>= avg-slippage u1000)
                            u20000000
                            (- u70000000 (/ (* (- avg-slippage ACCEPTABLE_SLIPPAGE) u50000000) u800))
                        )
                    )
                )
            )
        )
    )
)

;; Calculate composite score from components
(define-private (calculate-composite-score (vol-score uint) (win-score uint) (slip-score uint))
    (let
        (
            (weighted-vol (/ (* vol-score VOLUME_WEIGHT) SCORE_PRECISION))
            (weighted-win (/ (* win-score WIN_RATE_WEIGHT) SCORE_PRECISION))
            (weighted-slip (/ (* slip-score SLIPPAGE_WEIGHT) SCORE_PRECISION))
        )
        (+ weighted-vol (+ weighted-win weighted-slip))
    )
)

;; Apply time decay to score
(define-private (apply-time-decay (score uint) (last-block uint) (current-block uint))
    (let
        (
            (blocks-elapsed (- current-block last-block))
            (periods-elapsed (/ blocks-elapsed DECAY_PERIOD))
            ;; Apply decay for each period (compound) - always run fold but with 0 periods if none elapsed
            (decay-result (fold apply-single-decay
                (list u1 u2 u3 u4 u5 u6 u7 u8 u9 u10) ;; Max 10 periods decay
                { score: score, periods-remaining: periods-elapsed }))
        )
        (get score decay-result)
    )
)

;; Helper for applying single decay period
(define-private (apply-single-decay
    (iteration uint)
    (acc { score: uint, periods-remaining: uint }))
    (if (> (get periods-remaining acc) u0)
        {
            score: (/ (* (get score acc) DECAY_FACTOR) SCORE_PRECISION),
            periods-remaining: (- (get periods-remaining acc) u1)
        }
        acc
    )
)

;; =============================================
;; READ-ONLY FUNCTIONS
;; =============================================

;; Get trader profile
(define-read-only (get-trader-profile (trader principal))
    (map-get? traders trader)
)

;; Get trader's current score (with fresh decay calculation)
(define-read-only (get-current-score (trader principal))
    (match (map-get? traders trader)
        trader-data
        (let
            (
                (decayed-score (apply-time-decay
                    (get raw-score trader-data)
                    (get last-decay-block trader-data)
                    stacks-block-height))
            )
            (some {
                raw-score: (get raw-score trader-data),
                decayed-score: decayed-score,
                tier: (get tier trader-data)
            })
        )
        none
    )
)

;; Get trader statistics
(define-read-only (get-trader-stats (trader principal))
    (match (map-get? traders trader)
        trader-data
        (some {
            total-volume: (get total-volume trader-data),
            total-trades: (get total-trades trader-data),
            winning-trades: (get winning-trades trader-data),
            win-rate: (if (is-eq (get total-trades trader-data) u0)
                u0
                (/ (* (get winning-trades trader-data) u10000) (get total-trades trader-data))), ;; Basis points
            avg-slippage: (if (is-eq (get total-trades trader-data) u0)
                u0
                (/ (get total-slippage-bps trader-data) (get total-trades trader-data))),
            tier: (get tier trader-data),
            days-active: (/ (- stacks-block-height (get registered-at trader-data)) u144)
        })
        none
    )
)

;; Get specific trade record
(define-read-only (get-trade-record (trader principal) (index uint))
    (map-get? trade-records { trader: trader, index: index })
)

;; Get trader's latest trade index
(define-read-only (get-latest-trade-index (trader principal))
    (map-get? trader-trade-index trader)
)

;; Get global statistics
(define-read-only (get-global-stats)
    {
        total-traders: (var-get total-traders),
        total-volume: (var-get total-volume),
        total-trades: (var-get total-trades)
    }
)

;; Check if address is registered
(define-read-only (is-registered (trader principal))
    (is-some (map-get? traders trader))
)

;; Check if address is authorized reporter
(define-read-only (is-reporter (address principal))
    (default-to false (map-get? authorized-reporters address))
)

;; Get score breakdown for transparency
(define-read-only (get-score-breakdown (trader principal))
    (match (map-get? traders trader)
        trader-data
        (let
            (
                (volume-score (calculate-volume-score (get total-volume trader-data)))
                (win-rate-score (calculate-win-rate-score
                    (get winning-trades trader-data)
                    (get total-trades trader-data)))
                (slippage-score (calculate-slippage-score
                    (get total-slippage-bps trader-data)
                    (get total-trades trader-data)))
            )
            (some {
                volume-component: volume-score,
                win-rate-component: win-rate-score,
                slippage-component: slippage-score,
                volume-weight: VOLUME_WEIGHT,
                win-rate-weight: WIN_RATE_WEIGHT,
                slippage-weight: SLIPPAGE_WEIGHT,
                raw-composite: (calculate-composite-score volume-score win-rate-score slippage-score)
            })
        )
        none
    )
)

;; Compare two traders
(define-read-only (compare-traders (trader1 principal) (trader2 principal))
    (let
        (
            (score1 (get-current-score trader1))
            (score2 (get-current-score trader2))
        )
        (match score1
            s1 (match score2
                s2 (some {
                    trader1-score: (get decayed-score s1),
                    trader2-score: (get decayed-score s2),
                    higher-scorer: (if (> (get decayed-score s1) (get decayed-score s2))
                        trader1
                        trader2)
                })
                none)
            none)
    )
)

;; Get tier thresholds (for UI display)
(define-read-only (get-tier-thresholds)
    {
        tier1: TIER1_VOLUME,
        tier2: TIER2_VOLUME,
        tier3: TIER3_VOLUME
    }
)

;; Get scoring weights (for transparency)
(define-read-only (get-scoring-weights)
    {
        volume-weight: VOLUME_WEIGHT,
        win-rate-weight: WIN_RATE_WEIGHT,
        slippage-weight: SLIPPAGE_WEIGHT,
        decay-factor: DECAY_FACTOR,
        decay-period-blocks: DECAY_PERIOD
    }
)
