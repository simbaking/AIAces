// app2.js — Ace's Online Multiplayer Client (TAT-Style Offer System)

const CARD_BACK_SRC = '/images/cards/card-back.svg';
const CARD_PACK_URL = '/images/cards-pack.bin?v=1';
const DEFAULT_GAME_SPEED = 1.0;
const MIN_GAME_SPEED = 0.1;
const MAX_GAME_SPEED = 10.0;

const cardBlobUrls = new Map();
let cardPackLoaded = false;

const RANK_MAP_NUM = {
    ACE: 0, TWO: 1, THREE: 2, FOUR: 3, FIVE: 4, SIX: 5, SEVEN: 6,
    EIGHT: 7, NINE: 8, TEN: 9, JACK: 10, QUEEN: 11, KING: 12
};
const RANK_SHORT_MAP = {
    ACE: 'A', TWO: '2', THREE: '3', FOUR: '4', FIVE: '5', SIX: '6',
    SEVEN: '7', EIGHT: '8', NINE: '9', TEN: '10', JACK: 'J', QUEEN: 'Q', KING: 'K'
};
const VALID_JOKER_RANKS = ['THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE', 'TEN', 'JACK', 'QUEEN'];

function generateUuid() {
    if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
        return crypto.randomUUID();
    }
    return 'b-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2, 10);
}

function safeGetStorage(key) {
    try {
        return localStorage.getItem(key);
    } catch (e) {
        return null;
    }
}

function safeSetStorage(key, value) {
    try {
        localStorage.setItem(key, value);
    } catch (e) {
        // Ignore storage errors in restricted/private browsing modes
    }
}

function resolveBrowserId() {
    let baseId = safeGetStorage('aces_browser_id');
    if (!baseId) {
        baseId = generateUuid();
        safeSetStorage('aces_browser_id', baseId);
    }
    const params = new URLSearchParams(window.location.search);
    const seatKey = (params.get('seat') || '').trim().replace(/[^a-zA-Z0-9_-]/g, '');
    return seatKey ? `${baseId}-seat-${seatKey}` : baseId;
}

const MY_BROWSER_ID = resolveBrowserId();

let myPlayerId = null;
let currentGameId = null;
let spectatingGameId = null;

const CPU_LEVEL_LABELS = [
    'L0 · Random',
    'L1 · Greedy',
    'L2 · Sandbagger',
    'L3 · Mastermind',
    'L4 · Deceiver',
    'L5 · Profiler',
    'L6 · Tactician',
    'L7 · Counter-Meta',
    'L8 · Chameleon',
    'L9 · Manipulator',
    'L10 · Nash'
];

// Offer builder state
let offerHumans = 2;
let offerCpus = 2;
let offerCpuLevelMode = 'random'; // 'random' | 'average' | 'specific'
let offerCpuAvgLevel = 5.0;
let offerCpuSpecificLevels = [5, 5, 5, 5, 5];
let offerSpeed = DEFAULT_GAME_SPEED;
let offerTargetIds = []; // empty = Any / Open to All

// Live speed slider state (solo games only)
let serverGameSpeed = DEFAULT_GAME_SPEED;
let localSpeedInteractionUntil = 0;
let speedCommitTimer = null;
let lastSpeedSentAt = 0;
let pendingSpeedValue = null;

let isDragging = false;
let selectedHandCardIdx = null;
let selectedHandCardKey = null; // { suit, rank }
let suppressCardClickUntil = 0;
let activeTouchDrag = null;
let resizeSeatsTimer = null;
let hasFiredConfetti = false;
let hasClosedGameOverModal = false;

let gameHistory = [];
let isViewingHistory = false;
let historyIndex = 0;
let stateGeneration = 0;

let pollTimerId = null;
let pollInFlight = false;
let latestStateRequestId = 0;
let activeStateAbortController = null;
let actionInFlight = false;
let knownStateVersion = null;
let knownLobbyVersion = null;
let knownStateGameKey = null;
let cachedLobby = null;
let errorHighlightTimer = null;
let lastMoveCount = -1;
let lastRenderedGameId = null;
let lastRenderedMoveCount = null;
let lastRenderedGameOver = null;
let lastRenderedPlayerId = null;
let lastRenderedEffectKey = null;
let lastEffectModalSig = null;
let lastRenderedRenderKey = null;
let lastRenderedLobbyKey = null;
let lastRenderedPhase = null;
let sevenSelectedIdx = null;
let jokerDiscardSelected = [];
let lobbyFeedbackTimer = null;
let offerFeedbackTimer = null;

document.addEventListener('keydown', (e) => {
    const tag = e.target && e.target.tagName;
    if (e.key === 'ArrowLeft') {
        if (tag === 'INPUT' || tag === 'TEXTAREA') return;
        if (!window.currentGameState || window.currentGameState.phase === 'LOBBY') return;
        prevMove();
    } else if (e.key === 'ArrowRight') {
        if (tag === 'INPUT' || tag === 'TEXTAREA') return;
        if (!window.currentGameState || window.currentGameState.phase === 'LOBBY') return;
        nextMove();
    } else if (e.key === 'Escape') {
        clearSelectedHandCard();
        closeRulesModal();
        const jokerModal = document.getElementById('jokerModal');
        if (jokerModal && jokerModal.style.display !== 'none') {
            jokerModal.style.display = 'none';
        }
    }
});

document.addEventListener('click', (e) => {
    if (selectedHandCardIdx === null) return;
    const t = e.target;
    if (!t || typeof t.closest !== 'function') return;
    if (
        t.closest('.hand-card') ||
        t.closest('#cardActionBar') ||
        t.closest('#myStackSlot') ||
        t.closest('#myDiscardSlot') ||
        t.closest('.modal-overlay')
    ) {
        return;
    }
    clearSelectedHandCard();
});

function scheduleSeatReposition() {
    if (resizeSeatsTimer !== null) {
        clearTimeout(resizeSeatsTimer);
    }
    resizeSeatsTimer = setTimeout(() => {
        resizeSeatsTimer = null;
        repositionActiveSeats();
    }, 60);
}

window.addEventListener('resize', scheduleSeatReposition);
window.addEventListener('orientationchange', scheduleSeatReposition);
window.addEventListener('dragend', () => {
    if (!isDragging) return;
    resetDragState();
    lastRenderedMoveCount = null;
    lastRenderedRenderKey = null;
    fetchGameState({ force: true });
});
window.addEventListener('drop', () => {
    isDragging = false;
});
window.addEventListener('blur', () => {
    if (isDragging || activeTouchDrag) {
        resetDragState();
    }
});
window.addEventListener('touchcancel', () => {
    if (isDragging || activeTouchDrag) {
        resetDragState();
    }
});

function escapeHtml(value) {
    return String(value ?? '')
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

function browserParam() {
    return `browserid=${encodeURIComponent(MY_BROWSER_ID)}`;
}

function gameParam(overrideId) {
    const gid = overrideId !== undefined ? overrideId : (currentGameId || spectatingGameId || '');
    return gid ? `&gameid=${encodeURIComponent(gid)}` : '';
}

function clampGameSpeed(val) {
    const num = parseFloat(val);
    if (!Number.isFinite(num)) return DEFAULT_GAME_SPEED;
    return Math.min(MAX_GAME_SPEED, Math.max(MIN_GAME_SPEED, num));
}

function getGameSpeedSeconds() {
    return serverGameSpeed;
}

function updateHudSpeedUI(data) {
    const capsule = document.getElementById('hudSpeedCapsule');
    const slider = document.getElementById('gameSpeedSlider');
    const lockedBadge = document.getElementById('hudSpeedLockedBadge');
    const valueEl = document.getElementById('gameSpeedValue');
    if (!slider || !valueEl) return;

    const cpuCount = typeof data.cpuCount === 'number'
        ? data.cpuCount
        : ((data.players || []).filter(p => !p.isPc).length);
    const isLocked = Boolean(data.speedLocked || data.isSpectator);
    const speed = clampGameSpeed(data.gameSpeed ?? serverGameSpeed);

    if (cpuCount === 0) {
        if (capsule) capsule.style.display = 'none';
        slider.style.display = 'none';
        if (lockedBadge) lockedBadge.style.display = 'none';
        valueEl.textContent = 'No CPUs';
    } else if (isLocked) {
        if (capsule) capsule.style.display = '';
        slider.style.display = 'none';
        if (lockedBadge) lockedBadge.style.display = 'inline-block';
        valueEl.textContent = speed.toFixed(1) + 's';
    } else {
        if (capsule) capsule.style.display = '';
        slider.style.display = '';
        if (lockedBadge) lockedBadge.style.display = 'none';
        if (performance.now() > localSpeedInteractionUntil) {
            serverGameSpeed = speed;
            slider.value = String(speed);
            valueEl.textContent = speed.toFixed(1) + 's';
        }
    }
}

function sendSpeedToServer(speed) {
    if (!currentGameId) return;
    const clamped = clampGameSpeed(speed);
    lastSpeedSentAt = performance.now();
    fetch(`/api/speed?speed=${encodeURIComponent(clamped)}&${browserParam()}${gameParam(currentGameId)}`, {
        method: 'POST',
        cache: 'no-store'
    })
        .then(r => r.json())
        .then(data => {
            if (data && typeof data.gameSpeed === 'number') {
                serverGameSpeed = clampGameSpeed(data.gameSpeed);
            }
            if (data && data.state) {
                applyIncomingState(data.state);
            }
        })
        .catch(() => {});
}

function updateGameSpeed(val, isFinalCommit = false) {
    const clamped = clampGameSpeed(val);
    serverGameSpeed = clamped;
    localSpeedInteractionUntil = performance.now() + 700;
    const slider = document.getElementById('gameSpeedSlider');
    const valueEl = document.getElementById('gameSpeedValue');
    if (slider) slider.value = String(clamped);
    if (valueEl) valueEl.textContent = clamped.toFixed(1) + 's';

    if (isFinalCommit) {
        if (speedCommitTimer !== null) {
            clearTimeout(speedCommitTimer);
            speedCommitTimer = null;
        }
        pendingSpeedValue = null;
        sendSpeedToServer(clamped);
        return;
    }

    const now = performance.now();
    if (now - lastSpeedSentAt >= 80) {
        sendSpeedToServer(clamped);
    } else {
        pendingSpeedValue = clamped;
        if (speedCommitTimer === null) {
            speedCommitTimer = setTimeout(() => {
                speedCommitTimer = null;
                if (pendingSpeedValue !== null) {
                    const toSend = pendingSpeedValue;
                    pendingSpeedValue = null;
                    sendSpeedToServer(toSend);
                }
            }, Math.max(20, 80 - (now - lastSpeedSentAt)));
        }
    }
}

function showActionErrorToast(message, shakeEl) {
    const pill = document.querySelector('.hud-status-pill');
    const msgEl = document.getElementById('gameMessage');
    if (message && msgEl) {
        msgEl.textContent = message;
    }
    if (pill) {
        pill.classList.remove('is-error');
        void pill.offsetWidth;
        pill.classList.add('is-error');
        if (errorHighlightTimer !== null) clearTimeout(errorHighlightTimer);
        errorHighlightTimer = setTimeout(() => {
            pill.classList.remove('is-error');
            errorHighlightTimer = null;
        }, 1800);
    }
    if (shakeEl) {
        shakeEl.classList.remove('is-shaking');
        void shakeEl.offsetWidth;
        shakeEl.classList.add('is-shaking');
        setTimeout(() => shakeEl.classList.remove('is-shaking'), 360);
    }
}

function setLobbyFeedback(message, isOk = false) {
    const el = document.getElementById('lobbyFeedback');
    if (!el) return;
    if (lobbyFeedbackTimer !== null) {
        clearTimeout(lobbyFeedbackTimer);
        lobbyFeedbackTimer = null;
    }
    el.textContent = message || '';
    el.className = `lobby-feedback${isOk ? ' ok' : ''}`;
    if (message && isOk) {
        lobbyFeedbackTimer = setTimeout(() => {
            el.textContent = '';
            el.className = 'lobby-feedback';
        }, 3200);
    }
}

function setOfferFeedback(message, isOk = false) {
    const el = document.getElementById('offerFeedback');
    if (!el) return;
    if (offerFeedbackTimer !== null) {
        clearTimeout(offerFeedbackTimer);
        offerFeedbackTimer = null;
    }
    el.textContent = message || '';
    el.className = `lobby-feedback${isOk ? ' ok' : ''}`;
    if (message && isOk) {
        offerFeedbackTimer = setTimeout(() => {
            el.textContent = '';
            el.className = 'lobby-feedback';
        }, 3500);
    }
}

function setConnectionStatus(connected) {
    const pill = document.getElementById('lobbyOnlinePill');
    if (!pill) return;
    if (connected) {
        pill.className = 'lobby-online-pill';
        pill.innerHTML = '<span class="online-status-dot online"></span>Connected';
    } else {
        pill.className = 'lobby-online-pill disconnected';
        pill.innerHTML = '<span class="online-status-dot away"></span>Reconnecting...';
    }
}

function formatPlayerNameHtml(player) {
    if (myPlayerId && player.id === myPlayerId) {
        return `<span class="player-name">${escapeHtml(player.name)}</span><span class="you-chip">YOU</span>`;
    }
    if (player.isPc) {
        const dotCls = player.isOnline === false ? 'away' : 'online';
        const statusTitle = player.isOnline === false ? 'Away / Disconnected' : 'Online';
        return `<span class="online-status-dot ${dotCls}" title="${statusTitle}"></span><span class="player-name">${escapeHtml(player.name)}</span><span class="human-chip">PLAYER</span>`;
    }
    const match = /^(.+?)\s*\((L\d+)\)$/.exec(player.name || '');
    if (match) {
        return `<span class="player-name">${escapeHtml(match[1])}</span><span class="level-chip">${escapeHtml(match[2])}</span>`;
    }
    return `<span class="player-name">${escapeHtml(player.name)}</span>`;
}

function openRulesModal() {
    const modal = document.getElementById('rulesModal');
    if (modal) modal.style.display = 'flex';
}

function closeRulesModal() {
    const modal = document.getElementById('rulesModal');
    if (modal) modal.style.display = 'none';
}

function getSeatPosition(visualIdx, totalPlayers) {
    const tableEl = document.getElementById('poker-table');
    const rect = tableEl ? tableEl.getBoundingClientRect() : null;
    const w = (rect && rect.width > 0) ? rect.width : window.innerWidth;
    const h = (rect && rect.height > 0) ? rect.height : window.innerHeight;
    const aspect = w / Math.max(h, 1);

    // Portrait & near-square tables (phones & portrait tablets)
    if (aspect < 1.05) {
        const isNarrowPhone = w < 520;
        const portraitPresets = {
            2: [{ x: 50, y: 81.5 }, { x: 50, y: 18 }],
            3: [{ x: 50, y: 82 }, { x: 24.5, y: 21.5 }, { x: 75.5, y: 21.5 }],
            4: isNarrowPhone
                ? [{ x: 50, y: 86.2 }, { x: 23.5, y: 34.0 }, { x: 50, y: 11.8 }, { x: 76.5, y: 34.0 }]
                : [{ x: 50, y: 83 }, { x: 21, y: 49 }, { x: 50, y: 14.5 }, { x: 79, y: 49 }],
            5: [{ x: 50, y: 87.5 }, { x: 22.5, y: 67.5 }, { x: 23.0, y: 21.5 }, { x: 77.0, y: 21.5 }, { x: 77.5, y: 67.5 }],
            6: [{ x: 50, y: 87.8 }, { x: 22.5, y: 68.0 }, { x: 23.0, y: 27.6 }, { x: 50, y: 10.4 }, { x: 77.0, y: 27.6 }, { x: 77.5, y: 68.0 }]
        };
        const pPreset = portraitPresets[totalPlayers];
        if (pPreset && pPreset[visualIdx]) return pPreset[visualIdx];
        const angleDeg = 90 + (360 / totalPlayers) * visualIdx;
        const rad = angleDeg * (Math.PI / 180);
        return {
            x: 50 + Math.cos(rad) * 35,
            y: 49 + Math.sin(rad) * 37
        };
    }

    // Ultra-wide short landscape tables (phones in landscape)
    if (aspect > 1.95 && h < 360) {
        const shortPresets = {
            2: [{ x: 66, y: 72 }, { x: 34, y: 28 }],
            3: [{ x: 50, y: 79 }, { x: 18, y: 28 }, { x: 82, y: 28 }],
            4: [{ x: 66, y: 75 }, { x: 16, y: 55 }, { x: 34, y: 24 }, { x: 84, y: 42 }],
            5: [{ x: 50, y: 80 }, { x: 16, y: 65 }, { x: 22, y: 23 }, { x: 78, y: 23 }, { x: 84, y: 65 }],
            6: [{ x: 65, y: 77 }, { x: 16, y: 66 }, { x: 20, y: 23 }, { x: 38, y: 20 }, { x: 79, y: 23 }, { x: 84, y: 66 }]
        };
        const sPreset = shortPresets[totalPlayers];
        if (sPreset && sPreset[visualIdx]) return sPreset[visualIdx];
    }

    // Standard desktop / laptop / landscape tablet
    const presets = {
        2: [{ x: 50, y: 81.5 }, { x: 50, y: 15 }],
        3: [{ x: 50, y: 81.5 }, { x: 21, y: 27 }, { x: 79, y: 27 }],
        4: [{ x: 50, y: 81.5 }, { x: 17, y: 49 }, { x: 50, y: 15 }, { x: 83, y: 49 }],
        5: [{ x: 50, y: 81.5 }, { x: 19, y: 66 }, { x: 24, y: 23 }, { x: 76, y: 23 }, { x: 81, y: 66 }],
        6: [{ x: 50, y: 81.5 }, { x: 19, y: 67 }, { x: 23, y: 23 }, { x: 50, y: 15 }, { x: 77, y: 23 }, { x: 81, y: 67 }]
    };
    const preset = presets[totalPlayers];
    if (preset && preset[visualIdx]) return preset[visualIdx];
    const angleDeg = 90 + (360 / totalPlayers) * visualIdx;
    const rad = angleDeg * (Math.PI / 180);
    return {
        x: 50 + Math.cos(rad) * 41,
        y: 49 + Math.sin(rad) * 35
    };
}

function repositionActiveSeats() {
    const state = isViewingHistory && gameHistory[historyIndex]
        ? gameHistory[historyIndex]
        : window.currentGameState;
    if (!state || state.phase === 'LOBBY' || !Array.isArray(state.players)) return;
    const players = state.players;
    const totalPlayers = players.length;
    if (!totalPlayers) return;
    const myIdx = myPlayerId ? players.findIndex(p => p.id === myPlayerId) : -1;
    const seatOffset = myIdx >= 0 ? myIdx : 0;
    players.forEach((player, idx) => {
        const seatDiv = document.getElementById('playerSeat-' + player.id);
        if (!seatDiv) return;
        const visualIdx = (idx - seatOffset + totalPlayers) % totalPlayers;
        const pos = getSeatPosition(visualIdx, totalPlayers);
        seatDiv.style.left = `${pos.x}%`;
        seatDiv.style.top = `${pos.y}%`;
    });
}

function canActOnHandCards(state, isHistoryFrame = false) {
    if (!state || state.phase === 'LOBBY' || state.gameOver || state.effectState) return false;
    if (isViewingHistory || isHistoryFrame || !myPlayerId) return false;
    const players = Array.isArray(state.players) ? state.players : [];
    const currentPlayer = players[state.currentPlayerIndex];
    if (!currentPlayer || currentPlayer.id !== myPlayerId) return false;
    return Boolean(currentPlayer.hasDrawn);
}

function cleanupTouchDrag() {
    if (activeTouchDrag && activeTouchDrag.ghostEl) {
        activeTouchDrag.ghostEl.remove();
    }
    if (activeTouchDrag && activeTouchDrag.cardEl) {
        activeTouchDrag.cardEl.classList.remove('is-touch-dragging');
    }
    activeTouchDrag = null;
    isDragging = false;
    const myStack = document.getElementById('myStackSlot');
    const myDiscard = document.getElementById('myDiscardSlot');
    if (myStack) myStack.classList.remove('drop-active-gold');
    if (myDiscard) myDiscard.classList.remove('drop-active-orange');
}

function resetDragState() {
    cleanupTouchDrag();
    isDragging = false;
    const myStack = document.getElementById('myStackSlot');
    const myDiscard = document.getElementById('myDiscardSlot');
    if (myStack) myStack.classList.remove('drop-active-gold');
    if (myDiscard) myDiscard.classList.remove('drop-active-orange');
}

function isMyTurnBeforeDraw(state, isHistoryFrame = false) {
    if (!state || state.phase === 'LOBBY' || state.gameOver || state.effectState) return false;
    if (isViewingHistory || isHistoryFrame || !myPlayerId) return false;
    const players = Array.isArray(state.players) ? state.players : [];
    const currentPlayer = players[state.currentPlayerIndex];
    return Boolean(currentPlayer && currentPlayer.id === myPlayerId && !currentPlayer.hasDrawn);
}

function syncSelectedHandCardUI() {
    const state = window.currentGameState;
    const me = (state && myPlayerId && Array.isArray(state.players))
        ? state.players.find(p => p.id === myPlayerId)
        : null;
    const hand = (me && Array.isArray(me.hand)) ? me.hand : [];
    const handLen = hand.length;

    if (
        selectedHandCardIdx === null ||
        selectedHandCardIdx < 0 ||
        selectedHandCardIdx >= handLen ||
        !state ||
        state.phase === 'LOBBY' ||
        state.gameOver ||
        isViewingHistory
    ) {
        selectedHandCardIdx = null;
        selectedHandCardKey = null;
    } else if (hand[selectedHandCardIdx]) {
        selectedHandCardKey = {
            suit: hand[selectedHandCardIdx].suit,
            rank: hand[selectedHandCardIdx].rank
        };
    }

    const hasSelection = selectedHandCardIdx !== null;
    const canAct = hasSelection && canActOnHandCards(state, false);
    const mustDrawFirst = hasSelection && isMyTurnBeforeDraw(state, false);
    const showActionBar = canAct || mustDrawFirst;

    document.body.classList.toggle('has-selected-card', showActionBar);

    const wrappers = document.querySelectorAll('#humanHandContainer .card-wrapper');
    wrappers.forEach((el, idx) => {
        el.classList.toggle('is-selected', hasSelection && idx === selectedHandCardIdx);
    });

    const actionBar = document.getElementById('cardActionBar');
    const drawBtn = document.getElementById('cardActionDrawBtn');
    const playBtn = document.getElementById('cardActionPlayBtn');
    const discardBtn = document.getElementById('cardActionDiscardBtn');
    if (actionBar) {
        actionBar.style.display = showActionBar ? 'flex' : 'none';
    }
    if (drawBtn) drawBtn.style.display = mustDrawFirst ? 'inline-flex' : 'none';
    if (playBtn) playBtn.style.display = canAct ? 'inline-flex' : 'none';
    if (discardBtn) discardBtn.style.display = canAct ? 'inline-flex' : 'none';

    const myStack = document.getElementById('myStackSlot');
    const myDiscard = document.getElementById('myDiscardSlot');
    if (myStack) myStack.classList.toggle('drop-ready-gold', canAct);
    if (myDiscard) myDiscard.classList.toggle('drop-ready-orange', canAct);
}

function clearSelectedHandCard() {
    selectedHandCardIdx = null;
    selectedHandCardKey = null;
    syncSelectedHandCardUI();
}

function playSelectedHandCard() {
    if (selectedHandCardIdx === null) return;
    const idx = selectedHandCardIdx;
    clearSelectedHandCard();
    playCard(idx);
}

function discardSelectedHandCard() {
    if (selectedHandCardIdx === null) return;
    const idx = selectedHandCardIdx;
    clearSelectedHandCard();
    discardCard(idx);
}

function hitTestDropSlot(clientX, clientY) {
    const pad = 16;
    const stackEl = document.getElementById('myStackSlot');
    const discardEl = document.getElementById('myDiscardSlot');

    // Probe both direct fingertip and slightly above fingertip (where floating ghost sits on phones)
    const testPoints = [
        { x: clientX, y: clientY },
        { x: clientX, y: clientY - 26 }
    ];

    if (stackEl && discardEl) {
        const sr = stackEl.getBoundingClientRect();
        const dr = discardEl.getBoundingClientRect();
        const midX = (sr.right + dr.left) / 2;
        const top = Math.min(sr.top, dr.top) - pad;
        const bottom = Math.max(sr.bottom, dr.bottom) + pad;

        for (const pt of testPoints) {
            if (pt.y < top || pt.y > bottom) continue;
            if (pt.x >= sr.left - pad && pt.x < midX) return 'STACK';
            if (pt.x >= midX && pt.x <= dr.right + pad) return 'DISCARD';
        }
        return null;
    }

    for (const pt of testPoints) {
        if (stackEl) {
            const r = stackEl.getBoundingClientRect();
            if (pt.x >= r.left - pad && pt.x <= r.right + pad && pt.y >= r.top - pad && pt.y <= r.bottom + pad) {
                return 'STACK';
            }
        }
        if (discardEl) {
            const r = discardEl.getBoundingClientRect();
            if (pt.x >= r.left - pad && pt.x <= r.right + pad && pt.y >= r.top - pad && pt.y <= r.bottom + pad) {
                return 'DISCARD';
            }
        }
    }
    return null;
}

function positionTouchGhost(ghostEl, clientX, clientY) {
    if (!ghostEl) return;
    const w = ghostEl.offsetWidth || 96;
    const h = ghostEl.offsetHeight || 135;
    ghostEl.style.transform = `translate3d(${Math.round(clientX - w * 0.5)}px, ${Math.round(clientY - h * 0.86)}px, 0) rotate(3deg) scale(1.08)`;
}

function attachTouchDragHandlers(cardDiv) {
    const currentIndex = () => parseInt(cardDiv.dataset.cardIndex, 10);
    const currentImgSrc = () => {
        const img = cardDiv.querySelector('img');
        return img ? (img.currentSrc || img.getAttribute('src') || '') : '';
    };

    cardDiv.addEventListener('touchstart', (e) => {
        if (e.touches.length !== 1) return;
        const touch = e.touches[0];
        cleanupTouchDrag();
        activeTouchDrag = {
            cardIndex: currentIndex(),
            cardEl: cardDiv,
            startX: touch.clientX,
            startY: touch.clientY,
            lastX: touch.clientX,
            lastY: touch.clientY,
            moved: false,
            scrubbingOnly: false,
            ghostEl: null
        };
    }, { passive: true });

    cardDiv.addEventListener('touchmove', (e) => {
        if (!activeTouchDrag || activeTouchDrag.cardEl !== cardDiv || e.touches.length !== 1) return;
        const touch = e.touches[0];
        const dx = touch.clientX - activeTouchDrag.startX;
        const dy = touch.clientY - activeTouchDrag.startY;
        activeTouchDrag.lastX = touch.clientX;
        activeTouchDrag.lastY = touch.clientY;

        if (!activeTouchDrag.moved && !activeTouchDrag.scrubbingOnly) {
            if (Math.hypot(dx, dy) < 10) return;
            if (!canActOnHandCards(window.currentGameState, false)) {
                activeTouchDrag.scrubbingOnly = true;
            } else {
                activeTouchDrag.moved = true;
                activeTouchDrag.cardIndex = currentIndex();
                isDragging = true;
                cardDiv.classList.add('is-touch-dragging');

                const ghost = document.createElement('div');
                ghost.className = 'touch-drag-ghost';
                const imgSrc = currentImgSrc();
                ghost.innerHTML = `<img src="${escapeHtml(imgSrc)}" alt="" />`;
                document.body.appendChild(ghost);
                positionTouchGhost(ghost, touch.clientX, touch.clientY);
                activeTouchDrag.ghostEl = ghost;
            }
        }

        if (activeTouchDrag.scrubbingOnly) {
            if (e.cancelable) e.preventDefault();
            const elUnderFinger = document.elementFromPoint(touch.clientX, touch.clientY);
            const wrapper = elUnderFinger && typeof elUnderFinger.closest === 'function'
                ? elUnderFinger.closest('#humanHandContainer .card-wrapper')
                : null;
            if (wrapper && wrapper.dataset.cardIndex !== undefined) {
                const hoveredIdx = parseInt(wrapper.dataset.cardIndex, 10);
                if (Number.isFinite(hoveredIdx) && hoveredIdx !== selectedHandCardIdx) {
                    selectedHandCardIdx = hoveredIdx;
                    syncSelectedHandCardUI();
                }
            }
            return;
        }

        if (activeTouchDrag.moved) {
            if (e.cancelable) e.preventDefault();
            positionTouchGhost(activeTouchDrag.ghostEl, touch.clientX, touch.clientY);
            const target = hitTestDropSlot(touch.clientX, touch.clientY);
            const myStack = document.getElementById('myStackSlot');
            const myDiscard = document.getElementById('myDiscardSlot');
            if (myStack) myStack.classList.toggle('drop-active-gold', target === 'STACK');
            if (myDiscard) myDiscard.classList.toggle('drop-active-orange', target === 'DISCARD');
        }
    }, { passive: false });

    const finishTouch = (isCancel) => {
        if (!activeTouchDrag || activeTouchDrag.cardEl !== cardDiv) return;
        const drag = activeTouchDrag;
        const idx = drag.cardIndex;
        cleanupTouchDrag();
        if (drag.scrubbingOnly) {
            suppressCardClickUntil = performance.now() + 350;
            return;
        }
        if (drag.moved) {
            isDragging = false;
            suppressCardClickUntil = performance.now() + 350;
            if (!isCancel && canActOnHandCards(window.currentGameState, false)) {
                const target = hitTestDropSlot(drag.lastX, drag.lastY);
                if (target === 'STACK') {
                    clearSelectedHandCard();
                    playCard(idx);
                    return;
                }
                if (target === 'DISCARD') {
                    clearSelectedHandCard();
                    discardCard(idx);
                    return;
                }
            }
            if (window.currentGameState && window.currentGameState.phase !== 'LOBBY') {
                renderGame(window.currentGameState, { force: true });
            }
        }
    };

    cardDiv.addEventListener('touchend', () => finishTouch(false));
    cardDiv.addEventListener('touchcancel', () => finishTouch(true));
}

function getCardLogicalPath(suit, rank) {
    if (rank === 'JOKER') return '/images/cards/red_joker.png';
    const rankMap = {
        'ACE': 'ace', 'TWO': '2', 'THREE': '3', 'FOUR': '4', 'FIVE': '5',
        'SIX': '6', 'SEVEN': '7', 'EIGHT': '8', 'NINE': '9', 'TEN': '10',
        'JACK': 'jack', 'QUEEN': 'queen', 'KING': 'king'
    };
    const r = rankMap[rank] || String(rank || '').toLowerCase();
    const s = String(suit || '').toLowerCase();
    return `/images/cards/${r}_of_${s}.png`;
}

function getCardImagePath(suit, rank) {
    const logical = getCardLogicalPath(suit, rank);
    return cardBlobUrls.get(logical) || logical;
}

function setCardImgSource(imgEl, suit, rank) {
    if (!imgEl) return;
    const logical = getCardLogicalPath(suit, rank);
    const resolved = cardBlobUrls.get(logical) || logical;
    imgEl.dataset.logicalSrc = logical;
    if (imgEl.dataset.appliedSrc !== resolved) {
        imgEl.dataset.appliedSrc = resolved;
        imgEl.src = resolved;
    }
}

function preloadCardBitmapsIdle(urls) {
    let cursor = 0;
    const step = () => {
        const end = Math.min(cursor + 8, urls.length);
        for (; cursor < end; cursor++) {
            const im = new Image();
            im.src = urls[cursor];
            if (typeof im.decode === 'function') {
                im.decode().catch(() => {});
            }
        }
        if (cursor < urls.length) {
            if (typeof requestIdleCallback === 'function') {
                requestIdleCallback(step, { timeout: 250 });
            } else {
                setTimeout(step, 40);
            }
        }
    };
    if (typeof requestIdleCallback === 'function') {
        requestIdleCallback(step, { timeout: 200 });
    } else {
        setTimeout(step, 60);
    }
}

function loadCardAssetPack() {
    if (cardPackLoaded) return Promise.resolve();
    return fetch(CARD_PACK_URL, { cache: 'force-cache' })
        .then(res => {
            if (!res.ok) throw new Error(`HTTP ${res.status}`);
            return res.arrayBuffer();
        })
        .then(buf => {
            if (buf.byteLength < 8) throw new Error('Invalid card pack');
            const headerLen = new DataView(buf, 0, 4).getUint32(0, false);
            if (4 + headerLen > buf.byteLength) throw new Error('Truncated card pack header');
            const headerJson = new TextDecoder('utf-8').decode(new Uint8Array(buf, 4, headerLen));
            const manifest = JSON.parse(headerJson);
            const payloadOffset = 4 + headerLen;
            const urls = [];
            Object.entries(manifest).forEach(([logicalPath, span]) => {
                const [off, len] = span;
                const slice = buf.slice(payloadOffset + off, payloadOffset + off + len);
                const blobUrl = URL.createObjectURL(new Blob([slice], { type: 'image/png' }));
                cardBlobUrls.set(logicalPath, blobUrl);
                urls.push(blobUrl);
            });
            cardPackLoaded = true;
            document.querySelectorAll('img[data-logical-src]').forEach(img => {
                const blobUrl = cardBlobUrls.get(img.dataset.logicalSrc);
                if (blobUrl && img.dataset.appliedSrc !== blobUrl) {
                    img.dataset.appliedSrc = blobUrl;
                    img.src = blobUrl;
                }
            });
            preloadCardBitmapsIdle(urls);
        })
        .catch(() => {
            // Silently fall back to individual optimized /images/cards/*.png URLs
        });
}

function clearBoardForLobby() {
    currentGameId = null;
    gameHistory = [];
    isViewingHistory = false;
    historyIndex = 0;
    lastMoveCount = -1;
    lastRenderedGameId = null;
    lastRenderedMoveCount = null;
    lastRenderedGameOver = null;
    lastRenderedPlayerId = null;
    lastRenderedEffectKey = null;
    lastEffectModalSig = null;
    lastRenderedRenderKey = null;
    hasFiredConfetti = false;
    hasClosedGameOverModal = false;
    actionInFlight = false;
    sevenSelectedIdx = null;
    jokerDiscardSelected = [];
    resetDragState();
    selectedHandCardIdx = null;
    selectedHandCardKey = null;
    document.body.classList.remove('has-selected-card');
    const cardActionBar = document.getElementById('cardActionBar');
    if (cardActionBar) cardActionBar.style.display = 'none';
    window.sevenCardIdx = undefined;

    const opponentsContainer = document.getElementById('opponentsContainer');
    if (opponentsContainer) opponentsContainer.innerHTML = '';

    const humanHandContainer = document.getElementById('humanHandContainer');
    if (humanHandContainer) humanHandContainer.innerHTML = '';

    const pokerTable = document.getElementById('poker-table');
    if (pokerTable) {
        pokerTable.removeAttribute('data-players');
        pokerTable.removeAttribute('data-many-players');
    }

    const drawPileCount = document.getElementById('drawPileCount');
    if (drawPileCount) drawPileCount.textContent = '0';

    const deckPile = document.getElementById('deckPile');
    if (deckPile) deckPile.classList.remove('must-draw');

    const bottomCardContainer = document.getElementById('bottomCardContainer');
    if (bottomCardContainer) bottomCardContainer.style.display = 'none';

    const bottomCardImg = document.getElementById('bottomCardImg');
    if (bottomCardImg) bottomCardImg.removeAttribute('src');

    const turnIndicator = document.getElementById('turnIndicator');
    if (turnIndicator) turnIndicator.textContent = '...';

    const gameMessage = document.getElementById('gameMessage');
    if (gameMessage) gameMessage.textContent = 'Waiting in lobby...';

    const skipButton = document.getElementById('skipButton');
    if (skipButton) skipButton.style.display = 'none';

    const cpuActionBanner = document.getElementById('cpuActionBanner');
    if (cpuActionBanner) {
        cpuActionBanner.style.display = 'none';
        cpuActionBanner.textContent = '';
    }

    const spectatorBanner = document.getElementById('spectatorBanner');
    if (spectatorBanner) spectatorBanner.style.display = 'none';

    updateTimeTravelUI(null);

    const effectModal = document.getElementById('effectModal');
    if (effectModal) effectModal.style.display = 'none';

    const effectModalContent = document.getElementById('effectModalContent');
    if (effectModalContent) effectModalContent.innerHTML = '';

    queenSelectionState.moveCount = null;
    queenSelectionState.step = 'pick';
    queenSelectionState.keepIndices = [];
    queenSelectionState.putBackIndices = [];

    const jokerModal = document.getElementById('jokerModal');
    if (jokerModal) jokerModal.style.display = 'none';

    const gameOverModal = document.getElementById('gameOverModal');
    if (gameOverModal) gameOverModal.style.display = 'none';

    const confettiContainer = document.getElementById('confettiContainer');
    if (confettiContainer) confettiContainer.innerHTML = '';

    document.querySelectorAll('.flying-card-ghost, .effect-toast').forEach(el => el.remove());
}

function getLobbyMemberForMe(lobby) {
    if (!lobby || !Array.isArray(lobby.players)) return null;
    return lobby.players.find(p => p.isYou) || null;
}

// === Offer Builder Controls ===
function formatLevelNumber(val) {
    const num = Number(val);
    if (!Number.isFinite(num)) return '5';
    const rounded = Math.round(num * 10) / 10;
    return Number.isInteger(rounded) ? String(rounded) : rounded.toFixed(1);
}

function formatSpecificLevelsSummary(levels, compact = false) {
    if (!Array.isArray(levels) || levels.length === 0) return '';
    if (levels.length === 1) return `L${levels[0]}`;
    const first = levels[0];
    if (levels.every(l => l === first)) return `All L${first}`;
    return compact ? `L${levels.join('/')}` : levels.map(l => `L${l}`).join(', ');
}

function buildLevelOptionsHtml(selectedVal, includePlaceholder = false) {
    let html = includePlaceholder ? '<option value="">Set all...</option>' : '';
    for (let i = 0; i <= 10; i++) {
        const selected = (!includePlaceholder && Number(selectedVal) === i) ? ' selected' : '';
        html += `<option value="${i}"${selected}>${CPU_LEVEL_LABELS[i]}</option>`;
    }
    return html;
}

function updateOfferBuilderUI(lobby) {
    document.querySelectorAll('#offerHumanPills .cpu-pill').forEach(btn => {
        const val = parseInt(btn.getAttribute('data-humans'), 10);
        btn.classList.toggle('active', val === offerHumans);
    });

    if (offerHumans === 1 && offerCpus === 0) {
        offerCpus = 1;
    }

    document.querySelectorAll('#offerCpuPills .cpu-pill').forEach(btn => {
        const val = parseInt(btn.getAttribute('data-cpus'), 10);
        const disabled = (offerHumans === 1 && val === 0);
        btn.disabled = disabled;
        btn.classList.toggle('active', val === offerCpus);
    });

    const cpuLevelSection = document.getElementById('offerCpuLevelSection');
    if (cpuLevelSection) {
        cpuLevelSection.style.display = offerCpus > 0 ? 'flex' : 'none';
    }
    const speedSection = document.getElementById('offerSpeedSection');
    if (speedSection) {
        speedSection.style.display = offerCpus > 0 ? 'flex' : 'none';
    }

    document.querySelectorAll('#offerCpuModePills .cpu-pill').forEach(btn => {
        btn.classList.toggle('active', btn.getAttribute('data-mode') === offerCpuLevelMode);
    });

    const avgControls = document.getElementById('offerAvgLevelControls');
    const specificControls = document.getElementById('offerSpecificLevelControls');
    const levelMeta = document.getElementById('offerCpuLevelMeta');

    if (avgControls) {
        avgControls.style.display = (offerCpus > 0 && offerCpuLevelMode === 'average') ? 'block' : 'none';
    }
    if (specificControls) {
        specificControls.style.display = (offerCpus > 0 && offerCpuLevelMode === 'specific') ? 'block' : 'none';
    }

    const avgSlider = document.getElementById('offerAvgLevelSlider');
    if (avgSlider) avgSlider.value = String(offerCpuAvgLevel);
    const avgHint = document.getElementById('offerAvgHint');
    if (avgHint) {
        const avgStr = formatLevelNumber(offerCpuAvgLevel);
        avgHint.textContent = offerCpus === 1
            ? `Single CPU set to L${Math.round(offerCpuAvgLevel)} (${CPU_LEVEL_LABELS[Math.max(0, Math.min(10, Math.round(offerCpuAvgLevel)))]}).`
            : `Varied CPUs randomly rolled to average L${avgStr}.`;
    }

    if (offerCpus > 0 && offerCpuLevelMode === 'specific') {
        const allRow = document.getElementById('offerSpecificAllRow');
        const allSelect = document.getElementById('offerSpecificAllSelect');
        if (allRow) {
            allRow.style.display = offerCpus > 1 ? 'flex' : 'none';
        }
        if (allSelect && allSelect.options.length === 0) {
            allSelect.innerHTML = buildLevelOptionsHtml(null, true);
        }

        const slotsEl = document.getElementById('offerSpecificSlots');
        if (slotsEl) {
            if (slotsEl.dataset.renderedCount !== String(offerCpus)) {
                let html = '';
                for (let i = 0; i < offerCpus; i++) {
                    const lvl = offerCpuSpecificLevels[i];
                    html += `<div class="offer-specific-slot">
                        <label for="offerCpuSlot${i}" class="offer-slot-label">CPU ${i + 1}</label>
                        <select id="offerCpuSlot${i}" class="modern-select offer-level-select" onchange="setOfferSpecificLevel(${i}, this.value)">${buildLevelOptionsHtml(lvl, false)}</select>
                    </div>`;
                }
                slotsEl.innerHTML = html;
                slotsEl.dataset.renderedCount = String(offerCpus);
            } else {
                for (let i = 0; i < offerCpus; i++) {
                    const sel = document.getElementById(`offerCpuSlot${i}`);
                    if (sel && document.activeElement !== sel) {
                        sel.value = String(offerCpuSpecificLevels[i]);
                    }
                }
            }
            slotsEl.classList.toggle('single', offerCpus === 1);
        }
    }

    const activeSpecific = offerCpuSpecificLevels.slice(0, offerCpus);
    if (levelMeta) {
        if (offerCpuLevelMode === 'average') {
            levelMeta.textContent = `Avg L${formatLevelNumber(offerCpuAvgLevel)}`;
        } else if (offerCpuLevelMode === 'specific') {
            if (offerCpus === 1) {
                levelMeta.textContent = `L${activeSpecific[0]}`;
            } else {
                const avg = activeSpecific.reduce((sum, v) => sum + v, 0) / activeSpecific.length;
                levelMeta.textContent = `${formatSpecificLevelsSummary(activeSpecific, false)} · Avg ${formatLevelNumber(avg)}`;
            }
        } else {
            levelMeta.textContent = 'Random (L1–L10)';
        }
    }

    const speedSlider = document.getElementById('offerSpeedSlider');
    const speedVal = document.getElementById('offerSpeedValue');
    if (speedSlider) speedSlider.value = String(offerSpeed);
    if (speedVal) speedVal.textContent = offerSpeed.toFixed(1) + 's';

    const summaryPill = document.getElementById('offerSummaryPill');
    if (summaryPill) {
        const hLabel = offerHumans === 1 ? 'Solo' : `${offerHumans}P`;
        if (offerCpus === 0) {
            summaryPill.textContent = `${hLabel} · PvP`;
        } else {
            const cLabel = `${offerCpus} CPU${offerCpus === 1 ? '' : 's'}`;
            let lLabel = '';
            if (offerCpuLevelMode === 'average') {
                lLabel = ` · Avg L${formatLevelNumber(offerCpuAvgLevel)}`;
            } else if (offerCpuLevelMode === 'specific') {
                lLabel = ` · ${formatSpecificLevelsSummary(activeSpecific, true)}`;
            }
            summaryPill.textContent = `${hLabel} + ${cLabel}${lLabel} · ${offerSpeed.toFixed(1)}s`;
        }
    }

    const targetsSection = document.getElementById('offerTargetsSection');
    if (targetsSection) {
        targetsSection.style.display = offerHumans === 1 ? 'none' : 'block';
    }

    const postBtn = document.getElementById('postOfferBtn');
    if (postBtn) {
        postBtn.textContent = offerHumans === 1 ? 'START SOLO GAME' : 'POST GAME OFFER';
        const myMember = getLobbyMemberForMe(lobby);
        postBtn.disabled = Boolean(myMember && myMember.isBusy);
    }

    // Target chips
    const targetsList = document.getElementById('offerTargetsList');
    if (targetsList) {
        const others = ((lobby && Array.isArray(lobby.players)) ? lobby.players : []).filter(p => !p.isYou);
        // Prune target IDs no longer in lobby
        const validIds = new Set(others.map(p => p.id));
        offerTargetIds = offerTargetIds.filter(id => validIds.has(id));

        const anyActive = offerTargetIds.length === 0;
        let html = `<button type="button" class="target-chip${anyActive ? ' active' : ''}" onclick="toggleOfferTarget('Any')">Any / Open to All</button>`;
        others.forEach(p => {
            const active = offerTargetIds.includes(p.id);
            html += `<button type="button" class="target-chip${active ? ' active' : ''}" onclick="toggleOfferTarget('${escapeHtml(p.id)}')">${escapeHtml(p.name)}</button>`;
        });
        targetsList.innerHTML = html;
    }
}

function selectOfferHumans(count) {
    offerHumans = Math.max(1, Math.min(6, parseInt(count, 10) || 2));
    if (offerHumans === 1 && offerCpus === 0) {
        offerCpus = 1;
    }
    const lobby = window.currentGameState && window.currentGameState.lobby;
    updateOfferBuilderUI(lobby);
}

function selectOfferCpus(count) {
    const parsed = Math.max(0, Math.min(5, parseInt(count, 10) || 0));
    if (offerHumans === 1 && parsed === 0) return;
    offerCpus = parsed;
    const lobby = window.currentGameState && window.currentGameState.lobby;
    updateOfferBuilderUI(lobby);
}

function selectOfferCpuMode(mode) {
    if (mode !== 'random' && mode !== 'average' && mode !== 'specific') return;
    offerCpuLevelMode = mode;
    const lobby = window.currentGameState && window.currentGameState.lobby;
    updateOfferBuilderUI(lobby);
}

function updateOfferAvgLevel(val) {
    const num = parseFloat(val);
    if (!Number.isFinite(num)) return;
    const clamped = Math.max(0, Math.min(10, num));
    offerCpuAvgLevel = Math.round(clamped * 2) / 2;
    const lobby = window.currentGameState && window.currentGameState.lobby;
    updateOfferBuilderUI(lobby);
}

function setOfferSpecificLevel(idx, val) {
    const parsed = parseInt(val, 10);
    if (!Number.isFinite(parsed) || idx < 0 || idx >= offerCpuSpecificLevels.length) return;
    offerCpuSpecificLevels[idx] = Math.max(0, Math.min(10, parsed));
    const lobby = window.currentGameState && window.currentGameState.lobby;
    updateOfferBuilderUI(lobby);
}

function setAllOfferCpuLevels(val) {
    if (val === '' || val === null || val === undefined) return;
    const parsed = parseInt(val, 10);
    if (!Number.isFinite(parsed)) return;
    const clamped = Math.max(0, Math.min(10, parsed));
    offerCpuSpecificLevels = [clamped, clamped, clamped, clamped, clamped];
    const allSelect = document.getElementById('offerSpecificAllSelect');
    if (allSelect) allSelect.value = '';
    const lobby = window.currentGameState && window.currentGameState.lobby;
    updateOfferBuilderUI(lobby);
}

function updateOfferSpeed(val) {
    offerSpeed = clampGameSpeed(val);
    const lobby = window.currentGameState && window.currentGameState.lobby;
    updateOfferBuilderUI(lobby);
}

function toggleOfferTarget(id) {
    if (id === 'Any') {
        offerTargetIds = [];
    } else {
        const idx = offerTargetIds.indexOf(id);
        if (idx >= 0) {
            offerTargetIds.splice(idx, 1);
        } else {
            offerTargetIds.push(id);
        }
    }
    const lobby = window.currentGameState && window.currentGameState.lobby;
    updateOfferBuilderUI(lobby);
}

function submitGameOffer() {
    const state = window.currentGameState;
    const lobby = state && state.lobby;
    const myMember = getLobbyMemberForMe(lobby);

    const doCreate = () => {
        const targetsParam = offerHumans > 1 && offerTargetIds.length > 0
            ? offerTargetIds.join(',')
            : 'Any';
        let levelQuery = '';
        if (offerCpus > 0) {
            if (offerCpuLevelMode === 'average') {
                levelQuery = `&cpuavglevel=${encodeURIComponent(offerCpuAvgLevel)}`;
            } else if (offerCpuLevelMode === 'specific') {
                levelQuery = `&cpulevels=${encodeURIComponent(offerCpuSpecificLevels.slice(0, offerCpus).join(','))}`;
            }
        }
        const url = `/api/offers/create?humanseats=${encodeURIComponent(offerHumans)}&cpucount=${encodeURIComponent(offerCpus)}&cpuspeed=${encodeURIComponent(offerSpeed)}&targets=${encodeURIComponent(targetsParam)}${levelQuery}&${browserParam()}`;
        return fetch(url, { method: 'POST', cache: 'no-store' })
            .then(r => r.json())
            .then(res => {
                if (res && res.status === 'error') {
                    setOfferFeedback(res.error || 'Could not create offer.', false);
                    return;
                }
                if (res && res.gameStarted) {
                    spectatingGameId = null;
                    setOfferFeedback('', true);
                } else {
                    setOfferFeedback('Offer posted! Waiting for players to accept...', true);
                }
                lastRenderedLobbyKey = null;
                if (res && res.state) {
                    applyIncomingState(res.state);
                    return;
                }
                return fetchGameState({ force: true });
            })
            .catch(() => setOfferFeedback('Network error posting offer.', false));
    };

    if (!myMember) {
        const nameInput = document.getElementById('playerNameInput');
        const rawName = (nameInput ? nameInput.value : '').trim();
        if (!rawName) {
            setLobbyFeedback('Please enter your name and register first.', false);
            if (nameInput) nameInput.focus();
            return;
        }
        joinLobby(rawName).then(ok => {
            if (ok) doCreate();
        });
        return;
    }

    doCreate();
}

function acceptOffer(offerId) {
    const state = window.currentGameState;
    const myMember = getLobbyMemberForMe(state && state.lobby);
    if (!myMember) {
        setOfferFeedback('Register your player name first to accept offers.', false);
        const nameInput = document.getElementById('playerNameInput');
        if (nameInput) nameInput.focus();
        return;
    }
    fetch(`/api/offers/accept?offerid=${encodeURIComponent(offerId)}&${browserParam()}`, {
        method: 'POST',
        cache: 'no-store'
    })
        .then(r => r.json())
        .then(res => {
            if (res && res.status === 'error') {
                setOfferFeedback(res.error || 'Could not accept offer.', false);
                return;
            }
            if (res && res.gameStarted) {
                spectatingGameId = null;
            }
            lastRenderedLobbyKey = null;
            if (res && res.state) {
                applyIncomingState(res.state);
                return;
            }
            return fetchGameState({ force: true });
        })
        .catch(() => setOfferFeedback('Network error accepting offer.', false));
}

function startOfferNow(offerId) {
    fetch(`/api/offers/start?offerid=${encodeURIComponent(offerId)}&${browserParam()}`, {
        method: 'POST',
        cache: 'no-store'
    })
        .then(r => r.json())
        .then(res => {
            if (res && res.status === 'error') {
                setOfferFeedback(res.error || 'Could not start offer.', false);
                return;
            }
            spectatingGameId = null;
            lastRenderedLobbyKey = null;
            if (res && res.state) {
                applyIncomingState(res.state);
                return;
            }
            return fetchGameState({ force: true });
        })
        .catch(() => {});
}

function leaveOffer(offerId) {
    fetch(`/api/offers/leave?offerid=${encodeURIComponent(offerId)}&${browserParam()}`, {
        method: 'POST',
        cache: 'no-store'
    })
        .then(r => r.json().catch(() => null))
        .then(res => {
            lastRenderedLobbyKey = null;
            if (res && res.state) {
                applyIncomingState(res.state);
                return;
            }
            return fetchGameState({ force: true });
        })
        .catch(() => {});
}

function cancelOffer(offerId) {
    fetch(`/api/offers/cancel?offerid=${encodeURIComponent(offerId)}&${browserParam()}`, {
        method: 'POST',
        cache: 'no-store'
    })
        .then(r => r.json().catch(() => null))
        .then(res => {
            lastRenderedLobbyKey = null;
            if (res && res.state) {
                applyIncomingState(res.state);
                return;
            }
            return fetchGameState({ force: true });
        })
        .catch(() => {});
}

function watchOrRejoinGame(gameId, isParticipant) {
    if (isParticipant) {
        spectatingGameId = null;
    } else {
        spectatingGameId = gameId;
    }
    lastRenderedGameId = null;
    lastRenderedMoveCount = null;
    lastRenderedRenderKey = null;
    fetchGameState({ force: true });
}

function exitSpectatorMode() {
    spectatingGameId = null;
    lastRenderedPhase = null;
    lastRenderedLobbyKey = null;
    lastRenderedRenderKey = null;
    fetchGameState({ force: true });
}

function renderLobbyDashboard(state) {
    if (lastRenderedPhase !== 'LOBBY') {
        clearBoardForLobby();
        lastRenderedPhase = 'LOBBY';
    }

    const lobbyModal = document.getElementById('lobbyModal');
    if (lobbyModal) lobbyModal.style.display = 'flex';

    const lobby = state.lobby || { version: 0, players: [], offers: [], activeGames: [] };
    const lobbyKey = JSON.stringify({ lobby, yourPlayerId: state.yourPlayerId });
    if (lobbyKey === lastRenderedLobbyKey) {
        return;
    }
    lastRenderedLobbyKey = lobbyKey;

    const players = Array.isArray(lobby.players) ? lobby.players : [];
    const offers = Array.isArray(lobby.offers) ? lobby.offers : [];
    const activeGames = Array.isArray(lobby.activeGames) ? lobby.activeGames : [];
    const myMember = getLobbyMemberForMe(lobby);

    // 1. Register Player Panel
    const playerBadge = document.getElementById('lobbyPlayerCountBadge');
    if (playerBadge) playerBadge.textContent = String(players.length);

    const joinBtn = document.getElementById('joinLobbyBtn');
    const leaveBtn = document.getElementById('leaveLobbyBtn');
    if (joinBtn) joinBtn.textContent = myMember ? 'Update' : 'Register';
    if (leaveBtn) leaveBtn.style.display = (myMember && !myMember.isBusy) ? 'inline-flex' : 'none';

    const playersList = document.getElementById('lobbyPlayersList');
    if (playersList) {
        if (players.length === 0) {
            playersList.innerHTML = `<div class="lobby-empty-text">No players registered yet.</div>`;
        } else {
            playersList.innerHTML = players.map(p => {
                const dotCls = p.isOnline === false ? 'away' : 'online';
                const youChip = p.isYou ? `<span class="you-chip">YOU</span>` : '';
                const statusChip = p.isBusy
                    ? `<span class="status-chip busy">In Game</span>`
                    : `<span class="status-chip available">Available</span>`;
                const removeBtn = !p.isBusy
                    ? `<button type="button" class="lobby-kick-btn" title="Remove from lobby" onclick="leaveLobby('${escapeHtml(p.id)}')">&times;</button>`
                    : '';
                return `<div class="lobby-player-row${p.isYou ? ' is-you' : ''}">
                    <div class="lobby-player-left">
                        <span class="online-status-dot ${dotCls}" title="${p.isOnline === false ? 'Away' : 'Online'}"></span>
                        <span class="lobby-player-name">${escapeHtml(p.name)}</span>
                        ${youChip}
                    </div>
                    <div class="lobby-player-right">
                        ${statusChip}
                        ${removeBtn}
                    </div>
                </div>`;
            }).join('');
        }
    }

    // 2. Offer Builder Panel
    updateOfferBuilderUI(lobby);

    // 3. Open Offers Panel
    const offersBadge = document.getElementById('openOffersCount');
    if (offersBadge) offersBadge.textContent = String(offers.length);

    const offersList = document.getElementById('openOffersList');
    if (offersList) {
        if (offers.length === 0) {
            offersList.innerHTML = `<div class="lobby-empty-text">No open offers yet — post one to start a game!</div>`;
        } else {
            offersList.innerHTML = offers.map(o => {
                const joined = Array.isArray(o.joinedPlayers) ? o.joinedPlayers : [];
                const targets = Array.isArray(o.targets) ? o.targets : [];
                const isPrivate = targets.length > 0;
                const invitedNames = targets.filter(t => t.id !== o.creatorId).map(t => t.name);
                const joinedNames = joined.map(j => j.name).join(', ');
                const spdText = Number(o.cpuSpeed || 1).toFixed(1) + 's';
                const cpuBadge = o.cpuCount === 0 ? '0 CPUs (PvP)' : `${o.cpuCount} CPU${o.cpuCount === 1 ? '' : 's'}`;
                let levelTag = '';
                if (o.cpuCount > 0) {
                    if (Array.isArray(o.cpuLevels) && o.cpuLevels.length > 0) {
                        const summary = formatSpecificLevelsSummary(o.cpuLevels, false);
                        const avgSuffix = o.cpuLevels.length > 1 && !o.cpuLevels.every(l => l === o.cpuLevels[0])
                            ? ` (Avg ${formatLevelNumber(o.cpuLevels.reduce((a, b) => a + b, 0) / o.cpuLevels.length)})`
                            : '';
                        levelTag = `<span class="offer-badge level">${escapeHtml(summary + avgSuffix)}</span>`;
                    } else if (o.cpuAvgLevel !== null && o.cpuAvgLevel !== undefined) {
                        levelTag = `<span class="offer-badge level">Avg L${escapeHtml(formatLevelNumber(Number(o.cpuAvgLevel)))}</span>`;
                    } else if (o.hasFixedLevels) {
                        levelTag = `<span class="offer-badge level">Same Levels</span>`;
                    } else {
                        levelTag = `<span class="offer-badge">Random Lvls</span>`;
                    }
                }
                const privateTag = isPrivate
                    ? `<span class="offer-badge private">Invite: ${escapeHtml(invitedNames.join(', ') || 'Group')}</span>`
                    : '';

                let actionsHtml = '';
                if (o.canAccept) {
                    const label = o.humanSeats === 2
                        ? 'Accept & Start'
                        : `Join (${joined.length}/${o.humanSeats})`;
                    actionsHtml += `<button type="button" class="btn-accent offer-action-btn" onclick="acceptOffer(${o.id})">${label}</button>`;
                }
                if (o.canStartNow) {
                    actionsHtml += `<button type="button" class="btn-cool offer-action-btn" onclick="startOfferNow(${o.id})">Start Now (${joined.length}P)</button>`;
                }
                if (o.isJoined && !o.isCreator) {
                    actionsHtml += `<button type="button" class="btn-ghost offer-action-btn" onclick="leaveOffer(${o.id})">Leave</button>`;
                }
                if (o.isCreator) {
                    actionsHtml += `<button type="button" class="btn-ghost offer-action-btn" onclick="cancelOffer(${o.id})">Cancel</button>`;
                }
                if (!actionsHtml) {
                    const reason = !myMember
                        ? 'Register to accept'
                        : (myMember.isBusy ? 'Finish your game first' : (isPrivate ? 'Private invite' : 'Waiting'));
                    actionsHtml = `<span class="offer-joined-line">${reason}</span>`;
                }

                return `<div class="offer-item-card${o.isCreator || o.isJoined ? ' is-mine' : ''}">
                    <div class="offer-item-top">
                        <span class="offer-creator-name">${escapeHtml(o.creatorName)}</span>
                        <div class="offer-meta-badges">
                            <span class="offer-badge">${joined.length}/${o.humanSeats} Humans</span>
                            <span class="offer-badge">${cpuBadge}</span>
                            ${o.cpuCount > 0 ? `<span class="offer-badge speed">${spdText} CPU</span>` : ''}
                            ${levelTag}
                            ${privateTag}
                        </div>
                    </div>
                    <div class="offer-joined-line">Joined: ${escapeHtml(joinedNames || o.creatorName)}</div>
                    <div class="offer-actions">${actionsHtml}</div>
                </div>`;
            }).join('');
        }
    }

    // 4. Games in Progress Panel
    const gamesBadge = document.getElementById('activeGamesCount');
    if (gamesBadge) gamesBadge.textContent = String(activeGames.length);

    const gamesList = document.getElementById('activeGamesList');
    if (gamesList) {
        if (activeGames.length === 0) {
            gamesList.innerHTML = `<div class="lobby-empty-text">No games in progress.</div>`;
        } else {
            gamesList.innerHTML = activeGames.map(g => {
                const names = Array.isArray(g.playerNames) ? g.playerNames.join(', ') : '';
                let cpuText = ' (PvP)';
                if (g.cpuCount > 0) {
                    const spdText = `${Number(g.gameSpeed).toFixed(1)}s`;
                    const lvlText = (Array.isArray(g.cpuLevels) && g.cpuLevels.length > 0)
                        ? `${formatSpecificLevelsSummary(g.cpuLevels, false)} · `
                        : '';
                    cpuText = ` + ${g.cpuCount} CPU${g.cpuCount === 1 ? '' : 's'} (${lvlText}${spdText})`;
                }
                const btnLabel = g.isParticipant ? 'Rejoin &rarr;' : 'Watch Live &rarr;';
                const btnClass = g.isParticipant ? 'btn-accent' : 'btn-cool';
                return `<div class="active-game-row">
                    <div class="active-game-top">
                        <span class="active-game-players">${escapeHtml(names || 'Game')}${escapeHtml(cpuText)}</span>
                        <button type="button" class="${btnClass} offer-action-btn" onclick="watchOrRejoinGame('${escapeHtml(g.gameId)}', ${g.isParticipant ? 'true' : 'false'})">${btnLabel}</button>
                    </div>
                    <div class="offer-joined-line">Turn: ${escapeHtml(g.currentTurnName || '...')} · Move ${g.moveCount || 0}</div>
                </div>`;
            }).join('');
        }
    }
}

function joinLobby(customName) {
    const nameInput = document.getElementById('playerNameInput');
    const rawName = (customName !== undefined ? customName : (nameInput ? nameInput.value : '')).trim();
    if (!rawName) {
        setLobbyFeedback('Please enter your player name first.', false);
        if (nameInput) nameInput.focus();
        return Promise.resolve(false);
    }
    safeSetStorage('aces_player_name', rawName);
    if (nameInput && nameInput.value !== rawName) nameInput.value = rawName;

    return fetch(`/api/lobby/join?name=${encodeURIComponent(rawName)}&${browserParam()}`, {
        method: 'POST',
        cache: 'no-store'
    })
        .then(r => r.json())
        .then(res => {
            if (res && res.status === 'error') {
                setLobbyFeedback(res.error || 'Could not register.', false);
                return false;
            }
            setLobbyFeedback('Registered in lobby!', true);
            lastRenderedLobbyKey = null;
            if (res && res.state) {
                applyIncomingState(res.state);
                return true;
            }
            return fetchGameState({ force: true }).then(() => true);
        })
        .catch(() => {
            setLobbyFeedback('Could not reach server.', false);
            return false;
        });
}

function leaveLobby(targetId) {
    let url = `/api/lobby/leave?${browserParam()}`;
    if (targetId) {
        url += `&targetid=${encodeURIComponent(targetId)}`;
    }
    fetch(url, { method: 'POST', cache: 'no-store' })
        .then(r => r.json())
        .then(res => {
            if (res && res.status === 'error') {
                setLobbyFeedback(res.error || 'Could not remove player.', false);
            }
            lastRenderedLobbyKey = null;
            if (res && res.state) {
                applyIncomingState(res.state);
                return;
            }
            return fetchGameState({ force: true });
        })
        .catch(() => {});
}

function resetLobby() {
    if (!confirm('Reset the lobby and clear all offers, games, and registered players?')) return;
    spectatingGameId = null;
    currentGameId = null;
    fetch(`/api/lobby/reset?${browserParam()}`, { method: 'POST', cache: 'no-store' })
        .then(r => r.json().catch(() => null))
        .then(res => {
            lastRenderedLobbyKey = null;
            setLobbyFeedback('Lobby reset.', true);
            setOfferFeedback('', true);
            if (res && res.state) {
                applyIncomingState(res.state);
                return;
            }
            return fetchGameState({ force: true });
        })
        .catch(() => {});
}

function copyInviteLink() {
    const url = window.location.origin + window.location.pathname;
    const btn = document.getElementById('copyInviteBtn');
    const hint = document.getElementById('inviteHint');
    const isLocal = window.location.hostname === 'localhost' || window.location.hostname === '127.0.0.1';

    const onCopied = () => {
        if (btn) {
            const prev = btn.textContent;
            btn.textContent = 'Copied!';
            setTimeout(() => { btn.textContent = prev || 'Copy Invite Link'; }, 1800);
        }
        if (hint) {
            if (isLocal) {
                hint.style.display = 'block';
                hint.textContent = 'Tip: You are on localhost. To play with friends on different Wi-Fi networks, open and share your deployed public link (e.g. Render URL).';
            } else {
                hint.style.display = 'none';
            }
        }
    };

    if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
        navigator.clipboard.writeText(url).then(onCopied).catch(() => {
            window.prompt('Share this link:', url);
            onCopied();
        });
    } else {
        window.prompt('Share this link:', url);
        onCopied();
    }
}

function updateTimeTravelUI(state) {
    const controls = document.getElementById('timeTravelControls');
    if (!controls) return;
    if (!state || state.status === 'no-game' || state.phase === 'LOBBY') {
        controls.style.display = 'none';
        const liveMoveBtn = document.getElementById('liveMoveBtn');
        const moveIndicator = document.getElementById('moveIndicator');
        if (liveMoveBtn) liveMoveBtn.style.display = 'none';
        if (moveIndicator) {
            moveIndicator.textContent = 'Live';
            moveIndicator.classList.remove('viewing-history');
        }
        return;
    }
    controls.style.display = 'flex';
    const liveMoveBtn = document.getElementById('liveMoveBtn');
    const moveIndicator = document.getElementById('moveIndicator');

    if (isViewingHistory) {
        if (liveMoveBtn) liveMoveBtn.style.display = 'block';
        if (moveIndicator) {
            moveIndicator.textContent = `Move ${historyIndex + 1}`;
            moveIndicator.classList.add('viewing-history');
        }
    } else {
        if (liveMoveBtn) liveMoveBtn.style.display = 'none';
        if (moveIndicator) {
            moveIndicator.textContent = 'Live';
            moveIndicator.classList.remove('viewing-history');
        }
    }
}

function prevMove() {
    if (!window.currentGameState || window.currentGameState.phase === 'LOBBY') return;
    if (isViewingHistory && gameHistory.length > 0) {
        if (historyIndex > 0) {
            historyIndex--;
            renderGame(gameHistory[historyIndex], { force: true, isHistoryFrame: true });
            updateTimeTravelUI(gameHistory[historyIndex]);
        }
        return;
    }

    fetch(`/api/history?${browserParam()}${gameParam()}&t=${Date.now()}`, { cache: 'no-store' })
        .then(response => response.json())
        .then(history => {
            gameHistory = history;
            if (!Array.isArray(history) || history.length === 0) return;
            isViewingHistory = true;
            historyIndex = history.length - 1;
            if (historyIndex > 0) {
                historyIndex--;
            }
            renderGame(gameHistory[historyIndex], { force: true, isHistoryFrame: true });
            updateTimeTravelUI(gameHistory[historyIndex]);
        })
        .catch(err => {
            console.error('Error fetching history:', err);
        });
}

function nextMove() {
    if (!isViewingHistory || gameHistory.length === 0) return;
    if (historyIndex < gameHistory.length - 1) {
        historyIndex++;
        renderGame(gameHistory[historyIndex], { force: true, isHistoryFrame: true });
        updateTimeTravelUI(gameHistory[historyIndex]);
    } else {
        goLive();
    }
}

function goLive() {
    isViewingHistory = false;
    lastRenderedMoveCount = null;
    lastRenderedRenderKey = null;
    fetchGameState({ force: true });
}

function nextPollDelayMs(state) {
    if (!state || state.phase === 'LOBBY' || state.status === 'no-game' || state.gameOver) {
        return 1000;
    }
    const humanCount = typeof state.humanCount === 'number'
        ? state.humanCount
        : ((state.players || []).filter(p => p.isPc).length);
    const players = Array.isArray(state.players) ? state.players : [];
    const currentPlayer = players[state.currentPlayerIndex];
    const isSoloHumanTurn = humanCount <= 1 &&
        currentPlayer &&
        myPlayerId &&
        currentPlayer.id === myPlayerId &&
        (!state.effectState || state.effectState.player === myPlayerId);
    if (isSoloHumanTurn) {
        return 3500;
    }
    return Math.min(450, Math.max(160, Math.round(serverGameSpeed * 350)));
}

function scheduleNextPoll(state) {
    if (pollTimerId !== null) {
        clearTimeout(pollTimerId);
        pollTimerId = null;
    }
    pollTimerId = setTimeout(() => {
        pollTimerId = null;
        fetchGameState();
    }, nextPollDelayMs(state));
}

function applyIncomingState(data, options = {}) {
    if (!data || data.unchanged) {
        setConnectionStatus(true);
        scheduleNextPoll(window.currentGameState);
        return;
    }

    setConnectionStatus(true);

    if (data.lobby) {
        if (data.lobby.stub && cachedLobby) {
            data.lobby = {
                ...cachedLobby,
                version: data.lobby.version,
                yourActiveGameId: data.lobby.yourActiveGameId
            };
        } else if (!data.lobby.stub) {
            cachedLobby = data.lobby;
        }
    }

    // Auto-switch from spectating into our own newly launched game
    if (
        spectatingGameId &&
        data.lobby &&
        data.lobby.yourActiveGameId &&
        data.lobby.yourActiveGameId !== spectatingGameId
    ) {
        spectatingGameId = null;
        fetchGameState({ force: true });
        return;
    }

    const isLobby = (data.status === 'no-game' || data.phase === 'LOBBY');
    knownStateGameKey = isLobby ? 'lobby' : (data.gameId || '');
    knownStateVersion = (data.stateVersion !== undefined && data.stateVersion !== null)
        ? data.stateVersion
        : null;
    if (data.lobbyVersion) {
        knownLobbyVersion = data.lobbyVersion;
    }

    window.currentGameState = data;
    myPlayerId = data.yourPlayerId || null;

    if (isLobby) {
        if (spectatingGameId) spectatingGameId = null;
        renderLobbyDashboard(data);
        scheduleNextPoll(window.currentGameState);
        return;
    }

    currentGameId = data.gameId || currentGameId;
    if (typeof data.gameSpeed === 'number') {
        serverGameSpeed = clampGameSpeed(data.gameSpeed);
    }
    updateHudSpeedUI(data);

    if (lastRenderedPhase !== 'PLAYING' || lastRenderedGameId !== currentGameId) {
        lastRenderedPhase = 'PLAYING';
        lastRenderedGameId = currentGameId;
        lastRenderedLobbyKey = null;
        lastRenderedMoveCount = null;
        lastRenderedRenderKey = null;
        lastEffectModalSig = null;
        lastMoveCount = -1;
        hasFiredConfetti = false;
        hasClosedGameOverModal = false;
    }

    const lobbyModal = document.getElementById('lobbyModal');
    if (lobbyModal) lobbyModal.style.display = 'none';

    if (!isDragging && !isViewingHistory) {
        renderGame(data, { force: Boolean(options.forceRender) });
        updateTimeTravelUI(data);
    } else if (isViewingHistory) {
        updateTimeTravelUI(data);
    }

    scheduleNextPoll(window.currentGameState);
}

function fetchGameState(options = {}) {
    const force = Boolean(options && options.force);
    if (pollTimerId !== null) {
        clearTimeout(pollTimerId);
        pollTimerId = null;
    }
    if (pollInFlight && !force) return Promise.resolve();
    if (force && activeStateAbortController) {
        try {
            activeStateAbortController.abort();
        } catch (e) {
            // Ignore abort errors on superseded polls
        }
    }
    const reqId = ++latestStateRequestId;
    pollInFlight = true;
    const gen = stateGeneration;
    const reqGameId = spectatingGameId || '';
    let url = `/api/state?${browserParam()}${reqGameId ? '&gameid=' + encodeURIComponent(reqGameId) : ''}`;
    if (!force && knownStateGameKey) {
        url += `&kg=${encodeURIComponent(knownStateGameKey)}`;
        if (knownStateVersion !== null) {
            url += `&km=${encodeURIComponent(knownStateVersion)}`;
        }
        if (knownLobbyVersion) {
            url += `&kl=${encodeURIComponent(knownLobbyVersion)}`;
        }
    }
    url += `&t=${Date.now()}`;
    const controller = (typeof AbortController !== 'undefined') ? new AbortController() : null;
    activeStateAbortController = controller;
    const timeoutId = controller ? setTimeout(() => {
        try { controller.abort(); } catch (e) {}
    }, 10000) : null;

    return fetch(url, {
        cache: 'no-store',
        signal: controller ? controller.signal : undefined
    })
        .then(response => response.json())
        .then(data => {
            if (gen !== stateGeneration || reqId !== latestStateRequestId) return;
            applyIncomingState(data, { forceRender: force });
        })
        .catch(err => {
            if (gen !== stateGeneration || reqId !== latestStateRequestId) return;
            if (err && err.name === 'AbortError' && reqId !== latestStateRequestId) return;
            console.error('Failed to fetch state:', err);
            setConnectionStatus(false);
            const msg = document.getElementById('gameMessage');
            if (msg) msg.textContent = 'Reconnecting to server...';
            scheduleNextPoll(window.currentGameState);
        })
        .finally(() => {
            if (timeoutId !== null) clearTimeout(timeoutId);
            if (reqId === latestStateRequestId) {
                pollInFlight = false;
                activeStateAbortController = null;
            }
        });
}

function playAgain(keepLevels = false) {
    const gameOverModal = document.getElementById('gameOverModal');
    if (gameOverModal) gameOverModal.style.display = 'none';
    stateGeneration++;
    isViewingHistory = false;
    actionInFlight = false;
    knownStateVersion = null;
    knownStateGameKey = null;
    resetDragState();
    gameHistory = [];
    historyIndex = 0;
    lastMoveCount = -1;
    lastRenderedMoveCount = null;
    lastRenderedRenderKey = null;
    lastEffectModalSig = null;
    hasFiredConfetti = false;
    hasClosedGameOverModal = false;

    fetch(`/api/rematch?keeplevels=${keepLevels ? 'true' : 'false'}&${browserParam()}${gameParam()}`, {
        method: 'POST',
        cache: 'no-store'
    })
        .then(r => r.json())
        .then(res => {
            if (res && res.rematchOfferCreated) {
                spectatingGameId = null;
                currentGameId = null;
                lastRenderedPhase = null;
                lastRenderedLobbyKey = null;
                lastRenderedRenderKey = null;
                setOfferFeedback('Rematch offer posted for your group!', true);
            } else if (res && res.rematchOfferJoined) {
                spectatingGameId = null;
                currentGameId = null;
                lastRenderedPhase = null;
                lastRenderedLobbyKey = null;
                lastRenderedRenderKey = null;
                setOfferFeedback('Joined rematch offer! Waiting for remaining players...', true);
            } else if (res && res.gameStarted) {
                spectatingGameId = null;
                if (res.gameId) {
                    currentGameId = res.gameId;
                }
            }
            if (res && res.state) {
                applyIncomingState(res.state, { forceRender: true });
                return;
            }
            return fetchGameState({ force: true });
        })
        .catch(() => {
            fetchGameState({ force: true });
        });
}

function quitGame() {
    const state = window.currentGameState;
    if (state && state.isSpectator) {
        exitSpectatorMode();
        return;
    }
    if (state && state.phase === 'PLAYING' && !state.gameOver && state.humanCount > 1) {
        if (!confirm('Return all players in this game back to the lobby?')) {
            return;
        }
    }
    stateGeneration++;
    spectatingGameId = null;
    actionInFlight = false;
    knownStateVersion = null;
    knownStateGameKey = null;
    resetDragState();
    lastRenderedPhase = null;
    lastRenderedLobbyKey = null;
    lastRenderedRenderKey = null;
    lastEffectModalSig = null;
    fetch(`/api/game/leave?${browserParam()}${gameParam()}`, { method: 'POST', cache: 'no-store' })
        .then(r => r.json().catch(() => null))
        .then(res => {
            currentGameId = null;
            if (res && res.state) {
                applyIncomingState(res.state, { forceRender: true });
                return;
            }
            return fetchGameState({ force: true });
        })
        .catch(() => {
            fetchGameState({ force: true });
        });
}

function formatRankShort(rank) {
    if (!rank) return '';
    if (rank === 'JOKER') return '★';
    return RANK_SHORT_MAP[rank] || String(rank);
}

function getEffectiveCardRank(card, fallbackJokerVal) {
    if (!card) return null;
    if (card.rank === 'JOKER') {
        return card.jokerAs || fallbackJokerVal || null;
    }
    return card.rank;
}

function reconcileStackSlot(stackDiv, player) {
    const stack = Array.isArray(player.stack) ? player.stack : [];
    const stackLen = stack.length;
    const visualSize = Math.min(stackLen, 4);
    const vis = stack.slice(0, visualSize);
    const sig = vis.map(c => `${c.suit}:${c.rank}:${c.jokerAs || ''}`).join('|') + '#' + stackLen + '#' + (player.jokerVal || '');
    if (stackDiv.dataset.sig === sig) return;
    stackDiv.dataset.sig = sig;
    stackDiv.innerHTML = '';

    if (stackLen > 0) {
        for (let i = visualSize - 1; i >= 0; i--) {
            const card = stack[i];
            const offset = (visualSize - 1) - i;
            const img = document.createElement('img');
            img.className = 'card-img stacked-card';
            img.style.setProperty('--stack-offset', String(offset));
            img.draggable = false;
            setCardImgSource(img, card.suit, card.rank);
            stackDiv.appendChild(img);

            if (card.rank === 'JOKER') {
                const jRank = card.jokerAs || (i === 0 ? player.jokerVal : null);
                if (jRank) {
                    const jBadge = document.createElement('span');
                    jBadge.className = 'joker-value-badge';
                    jBadge.style.setProperty('--stack-offset', String(offset));
                    jBadge.title = `Joker acting as ${jRank}`;
                    jBadge.textContent = `=${formatRankShort(jRank)}`;
                    stackDiv.appendChild(jBadge);
                }
            }
        }
        if (stackLen > 1) {
            const depthBadge = document.createElement('span');
            depthBadge.className = 'stack-depth-badge';
            depthBadge.title = `${stackLen} cards in stack`;
            depthBadge.textContent = String(stackLen);
            stackDiv.appendChild(depthBadge);
        }
    } else {
        const label = document.createElement('div');
        label.className = 'slot-empty-label';
        label.textContent = 'STACK';
        stackDiv.appendChild(label);
    }
}

function reconcileDiscardSlot(discardDiv, player) {
    const disc = Array.isArray(player.discardPile) ? player.discardPile : [];
    const topDiscard = disc.length > 0 ? disc[0] : null;
    const sig = topDiscard ? `${topDiscard.suit}:${topDiscard.rank}` : 'empty';
    if (discardDiv.dataset.sig === sig) return;
    discardDiv.dataset.sig = sig;
    discardDiv.innerHTML = '';

    if (topDiscard) {
        const img = document.createElement('img');
        img.className = 'card-img';
        img.draggable = false;
        setCardImgSource(img, topDiscard.suit, topDiscard.rank);
        discardDiv.appendChild(img);
    } else {
        const label = document.createElement('div');
        label.className = 'slot-empty-label';
        label.textContent = 'DISCARD';
        discardDiv.appendChild(label);
    }
}

function reconcileCpuHand(seatDiv, handSize) {
    let handDiv = seatDiv.querySelector('.cpu-hand');
    if (handSize <= 0) {
        if (handDiv) handDiv.remove();
        return;
    }
    if (!handDiv) {
        handDiv = document.createElement('div');
        handDiv.className = 'cpu-hand';
        seatDiv.appendChild(handDiv);
    }
    const countStr = String(handSize);
    if (handDiv.dataset.count === countStr) return;
    handDiv.dataset.count = countStr;
    handDiv.title = `${handSize} card${handSize === 1 ? '' : 's'} in hand`;
    handDiv.style.setProperty('--hand-size', countStr);
    while (handDiv.children.length > handSize) {
        handDiv.lastElementChild.remove();
    }
    while (handDiv.children.length < handSize) {
        const back = document.createElement('div');
        back.className = 'cpu-card-back';
        handDiv.appendChild(back);
    }
    for (let i = 0; i < handSize; i++) {
        const back = handDiv.children[i];
        back.style.setProperty('--fan-i', String(i));
        back.style.setProperty('--fan-total', countStr);
    }
}

function bindMyStackDropHandlers(stackDiv) {
    if (stackDiv.dataset.dropBound === '1') return;
    stackDiv.dataset.dropBound = '1';
    stackDiv.id = 'myStackSlot';
    stackDiv.ondragover = (e) => {
        const st = window.currentGameState;
        const me = st && myPlayerId && Array.isArray(st.players)
            ? st.players.find(p => p.id === myPlayerId)
            : null;
        if (!st || !me || !canActOnHandCards(st, false)) return;
        e.preventDefault();
        e.dataTransfer.dropEffect = 'move';
        stackDiv.classList.add('drop-active-gold');
    };
    stackDiv.ondragleave = () => {
        stackDiv.classList.remove('drop-active-gold');
    };
    stackDiv.ondrop = (e) => {
        e.preventDefault();
        isDragging = false;
        stackDiv.classList.remove('drop-active-gold');
        const cardIndex = e.dataTransfer.getData('text/plain');
        if (cardIndex !== '') {
            clearSelectedHandCard();
            playCard(parseInt(cardIndex, 10));
        }
    };
    stackDiv.onclick = () => {
        if (selectedHandCardIdx !== null && canActOnHandCards(window.currentGameState, false)) {
            playSelectedHandCard();
        }
    };
}

function bindMyDiscardDropHandlers(discardDiv) {
    if (discardDiv.dataset.dropBound === '1') return;
    discardDiv.dataset.dropBound = '1';
    discardDiv.id = 'myDiscardSlot';
    discardDiv.ondragover = (e) => {
        const st = window.currentGameState;
        if (!st || !canActOnHandCards(st, false)) return;
        e.preventDefault();
        e.dataTransfer.dropEffect = 'move';
        discardDiv.classList.add('drop-active-orange');
    };
    discardDiv.ondragleave = () => {
        discardDiv.classList.remove('drop-active-orange');
    };
    discardDiv.ondrop = (e) => {
        e.preventDefault();
        isDragging = false;
        discardDiv.classList.remove('drop-active-orange');
        const cardIndex = e.dataTransfer.getData('text/plain');
        if (cardIndex !== '') {
            clearSelectedHandCard();
            discardCard(parseInt(cardIndex, 10));
        }
    };
    discardDiv.onclick = () => {
        if (selectedHandCardIdx !== null && canActOnHandCards(window.currentGameState, false)) {
            discardSelectedHandCard();
        }
    };
}

function createHandCardElement() {
    const cardDiv = document.createElement('div');
    cardDiv.className = 'card-wrapper hand-card';

    const innerContainer = document.createElement('div');
    innerContainer.className = 'card-container';

    const img = document.createElement('img');
    img.className = 'card-img';
    img.draggable = false;

    innerContainer.appendChild(img);
    cardDiv.appendChild(innerContainer);

    cardDiv.ondragstart = (e) => {
        if (!canActOnHandCards(window.currentGameState, false)) {
            e.preventDefault();
            return;
        }
        e.dataTransfer.setData('text/plain', cardDiv.dataset.cardIndex || '0');
        e.dataTransfer.effectAllowed = 'move';
        isDragging = true;
    };
    cardDiv.ondragend = () => {
        isDragging = false;
        if (window.currentGameState && window.currentGameState.phase !== 'LOBBY') {
            renderGame(window.currentGameState, { force: true });
        }
    };

    cardDiv.onclick = (e) => {
        if (performance.now() < suppressCardClickUntil) return;
        e.stopPropagation();
        if (isViewingHistory) return;
        const idx = parseInt(cardDiv.dataset.cardIndex, 10);
        if (!Number.isFinite(idx)) return;

        const st = window.currentGameState;
        const me = st && myPlayerId && Array.isArray(st.players)
            ? st.players.find(p => p.id === myPlayerId)
            : null;
        if (selectedHandCardIdx === idx) {
            selectedHandCardIdx = null;
            selectedHandCardKey = null;
        } else {
            selectedHandCardIdx = idx;
            selectedHandCardKey = (me && me.hand && me.hand[idx])
                ? { suit: me.hand[idx].suit, rank: me.hand[idx].rank }
                : null;
        }
        syncSelectedHandCardUI();

        const currentPlayer = st && Array.isArray(st.players) ? st.players[st.currentPlayerIndex] : null;
        const isMyTurn = Boolean(currentPlayer && myPlayerId && currentPlayer.id === myPlayerId);
        if (
            selectedHandCardIdx !== null &&
            isMyTurn &&
            me &&
            !me.hasDrawn &&
            !st.effectState &&
            !st.gameOver
        ) {
            const deckEl = document.getElementById('deckPile');
            if (deckEl && typeof deckEl.animate === 'function') {
                deckEl.animate(
                    [
                        { transform: 'scale(1)' },
                        { transform: 'translateY(-8px) scale(1.1)' },
                        { transform: 'scale(1)' }
                    ],
                    { duration: 320, easing: 'ease-out' }
                );
            }
        }
    };

    attachTouchDragHandlers(cardDiv);
    return cardDiv;
}

function renderGame(state, options = {}) {
    const force = Boolean(options.force);
    const isHistoryFrame = Boolean(options.isHistoryFrame);
    const effectKey = JSON.stringify(state.effectState || null);

    // Update spectator banner
    const spectatorBanner = document.getElementById('spectatorBanner');
    const spectatorBannerText = document.getElementById('spectatorBannerText');
    if (spectatorBanner) {
        const showSpec = Boolean(state.isSpectator && !isHistoryFrame);
        spectatorBanner.style.display = showSpec ? 'flex' : 'none';
        if (showSpec && spectatorBannerText) {
            const humans = (state.players || []).filter(p => p.isPc).map(p => p.name).join(', ');
            spectatorBannerText.textContent = humans ? `Watching ${humans} live.` : 'Watching live game.';
        }
    }

    // Update waiting banner for another player's active card ability
    const cpuActionBanner = document.getElementById('cpuActionBanner');
    if (cpuActionBanner) {
        if (!state.gameOver && !isHistoryFrame && state.effectState && state.effectState.player !== myPlayerId) {
            const owner = (state.players || []).find(p => p.id === state.effectState.player);
            const ownerName = owner ? owner.name : 'Another player';
            cpuActionBanner.textContent = `Waiting for ${ownerName} to resolve ${state.effectState.type}...`;
            cpuActionBanner.style.display = 'block';
        } else {
            cpuActionBanner.style.display = 'none';
            cpuActionBanner.textContent = '';
        }
    }

    // Flicker-free check
    const playersListForKey = Array.isArray(state.players) ? state.players : [];
    const me = myPlayerId ? playersListForKey.find(p => p.id === myPlayerId) : null;
    const renderKey = JSON.stringify({
        gameId: state.gameId || currentGameId,
        moveCount: state.moveCount,
        stateVersion: state.stateVersion,
        gameOver: Boolean(state.gameOver),
        myPlayerId,
        currentPlayerIndex: state.currentPlayerIndex,
        drawPileSize: state.drawPileSize,
        gameMessage: state.gameMessage || '',
        effectKey,
        hasDrawn: me ? Boolean(me.hasDrawn) : null,
        handLen: (me && Array.isArray(me.hand)) ? me.hand.length : 0,
        isHistoryFrame
    });

    if (!force && renderKey === lastRenderedRenderKey) {
        return;
    }

    const wasUninitialized = (lastMoveCount === -1);
    const shouldAnimateMove = (!isHistoryFrame && !wasUninitialized && state.moveCount !== lastMoveCount);
    const prevMoveMessage = state.gameMessage || '';

    lastRenderedMoveCount = state.moveCount;
    lastRenderedGameOver = Boolean(state.gameOver);
    lastRenderedPlayerId = myPlayerId;
    lastRenderedEffectKey = effectKey;
    lastRenderedRenderKey = renderKey;

    if (!isHistoryFrame && state.moveCount !== lastMoveCount) {
        lastMoveCount = state.moveCount;
        // Preserve selected hand card across opponent/CPU moves if still present
        if (selectedHandCardIdx !== null && me && Array.isArray(me.hand) && selectedHandCardKey) {
            const sameSlot = me.hand[selectedHandCardIdx];
            if (sameSlot && sameSlot.suit === selectedHandCardKey.suit && sameSlot.rank === selectedHandCardKey.rank) {
                // Keep current index
            } else {
                const movedIdx = me.hand.findIndex(
                    c => c.suit === selectedHandCardKey.suit && c.rank === selectedHandCardKey.rank
                );
                if (movedIdx >= 0) {
                    selectedHandCardIdx = movedIdx;
                } else {
                    selectedHandCardIdx = null;
                    selectedHandCardKey = null;
                }
            }
        }
    }

    const msgEl = document.getElementById('gameMessage');
    if (msgEl) msgEl.textContent = state.gameMessage || "Playing Ace's!";
    const countEl = document.getElementById('drawPileCount');
    if (countEl) countEl.textContent = state.drawPileSize || 0;

    const bottomContainer = document.getElementById('bottomCardContainer');
    const bottomImg = document.getElementById('bottomCardImg');
    if (bottomContainer && bottomImg) {
        if (state.bottomCard && state.drawPileSize > 0) {
            setCardImgSource(bottomImg, state.bottomCard.suit, state.bottomCard.rank);
            bottomContainer.style.display = 'block';
        } else {
            bottomContainer.style.display = 'none';
        }
    }

    if (state.gameOver && !isHistoryFrame) {
        if (!hasClosedGameOverModal) {
            document.getElementById('gameOverModal').style.display = 'flex';
        }
        const winnerName = (state.gameMessage || '').replace(' Wins!', '');
        document.getElementById('victoryWinnerName').textContent = winnerName;
        const winner = (state.players || []).find(p => p.name === winnerName);
        const aceCard = document.getElementById('victoryAceCard');
        if (aceCard) {
            if (winner && winner.topStack) {
                setCardImgSource(aceCard, winner.topStack.suit, winner.topStack.rank);
            } else {
                setCardImgSource(aceCard, 'SPADES', 'ACE');
            }
        }

        if (!hasFiredConfetti) {
            hasFiredConfetti = true;
            createConfetti();
            setTimeout(createConfetti, 1500);
            setTimeout(createConfetti, 3000);
        }
    } else if (!state.gameOver) {
        hasFiredConfetti = false;
        hasClosedGameOverModal = false;
        const gameOverModal = document.getElementById('gameOverModal');
        if (gameOverModal) gameOverModal.style.display = 'none';
    }

    const effectModalEl = document.getElementById('effectModal');
    if (state.effectState && myPlayerId && state.effectState.player === myPlayerId && !state.gameOver && !isViewingHistory && !isHistoryFrame) {
        const modalSig = `${state.gameId || currentGameId}:${state.moveCount}:${effectKey}`;
        if (modalSig !== lastEffectModalSig) {
            lastEffectModalSig = modalSig;
            sevenSelectedIdx = null;
            jokerDiscardSelected = [];
            renderEffectModal(state);
        }
        if (effectModalEl) effectModalEl.style.display = 'flex';
    } else {
        lastEffectModalSig = null;
        if (effectModalEl) effectModalEl.style.display = 'none';
    }

    const players = playersListForKey;
    const currentPlayer = players[state.currentPlayerIndex];
    const isMyTurn = Boolean(currentPlayer && myPlayerId && currentPlayer.id === myPlayerId);

    const turnInd = document.getElementById('turnIndicator');
    if (turnInd) turnInd.textContent = currentPlayer ? currentPlayer.name : 'Unknown';

    const isCCW = state.turnDir === -1;
    const turnDirBadge = document.getElementById('turnDirBadge');
    const turnDirIcon = document.getElementById('turnDirIcon');
    const turnDirText = document.getElementById('turnDirText');
    const tableTurnRing = document.getElementById('tableTurnRing');

    if (turnDirBadge && turnDirIcon && turnDirText) {
        turnDirBadge.className = `turn-dir-badge ${isCCW ? 'ccw' : 'cw'}`;
        turnDirIcon.textContent = isCCW ? '↺' : '↻';
        turnDirText.textContent = isCCW ? 'CCW' : 'CW';
        turnDirBadge.title = isCCW ? 'Turn Direction: Counter-Clockwise' : 'Turn Direction: Clockwise';
    }
    if (tableTurnRing) {
        tableTurnRing.className = `table-turn-ring ${isCCW ? 'ccw' : 'cw'}`;
    }

    const deckPile = document.getElementById('deckPile');
    if (deckPile) {
        const mustDraw = Boolean(isMyTurn && me && !me.hasDrawn && !state.effectState && !state.gameOver && !isViewingHistory && !isHistoryFrame);
        deckPile.classList.toggle('must-draw', mustDraw);
    }

    const skipBtn = document.getElementById('skipButton');
    if (skipBtn) {
        const canEndTurn = Boolean(isMyTurn && me && me.hasDrawn && !state.effectState && !state.gameOver && !isViewingHistory && !isHistoryFrame);
        skipBtn.style.display = canEndTurn ? 'block' : 'none';
    }

    const opponentsContainer = document.getElementById('opponentsContainer');
    const humanHandContainer = document.getElementById('humanHandContainer');

    const totalPlayers = players.length;
    const pokerTable = document.getElementById('poker-table');
    if (pokerTable) {
        pokerTable.dataset.players = String(totalPlayers);
        pokerTable.dataset.manyPlayers = totalPlayers >= 7 ? 'true' : 'false';
    }

    // Reconcile seats in place so card images & click targets are never needlessly destroyed
    const validSeatIds = new Set(players.map(p => 'playerSeat-' + p.id));
    Array.from(opponentsContainer.children).forEach(child => {
        if (!validSeatIds.has(child.id)) {
            child.remove();
        }
    });

    const myIdx = myPlayerId ? players.findIndex(p => p.id === myPlayerId) : -1;
    const seatOffset = myIdx >= 0 ? myIdx : 0;

    players.forEach((player, idx) => {
        const visualIdx = (idx - seatOffset + totalPlayers) % totalPlayers;
        const pos = getSeatPosition(visualIdx, totalPlayers);
        const isActive = idx === state.currentPlayerIndex;
        const isMe = Boolean(myPlayerId && player.id === myPlayerId);
        const seatId = 'playerSeat-' + player.id;

        let seatDiv = document.getElementById(seatId);
        let infoDiv, stackDiv, discardDiv;

        if (!seatDiv) {
            seatDiv = document.createElement('div');
            seatDiv.id = seatId;

            const seatHeader = document.createElement('div');
            seatHeader.className = 'seat-header';

            infoDiv = document.createElement('div');
            infoDiv.className = 'player-info';
            seatHeader.appendChild(infoDiv);

            const stackArea = document.createElement('div');
            stackArea.className = 'stack-area';

            stackDiv = document.createElement('div');
            stackDiv.className = 'card-slot stack stack-slot cascading-stack deck-3d';
            stackArea.appendChild(stackDiv);

            discardDiv = document.createElement('div');
            discardDiv.className = 'card-slot stack discard-slot deck-3d';
            stackArea.appendChild(discardDiv);

            seatDiv.appendChild(seatHeader);
            seatDiv.appendChild(stackArea);
            opponentsContainer.appendChild(seatDiv);
        } else {
            infoDiv = seatDiv.querySelector('.player-info');
            stackDiv = seatDiv.querySelector('.stack-slot');
            discardDiv = seatDiv.querySelector('.discard-slot');
        }

        const seatClass = `seat${isActive ? ' active-turn' : ''}${isMe ? ' is-me' : ''}`;
        if (seatDiv.className !== seatClass) seatDiv.className = seatClass;

        const leftStr = `${pos.x}%`;
        const topStr = `${pos.y}%`;
        if (seatDiv.style.left !== leftStr) seatDiv.style.left = leftStr;
        if (seatDiv.style.top !== topStr) seatDiv.style.top = topStr;

        const infoHtml = formatPlayerNameHtml(player) + (isActive ? '<span class="turn-dot" aria-hidden="true"></span>' : '');
        if (infoDiv.dataset.html !== infoHtml) {
            infoDiv.dataset.html = infoHtml;
            infoDiv.innerHTML = infoHtml;
        }

        if (isMe) {
            bindMyStackDropHandlers(stackDiv);
            bindMyDiscardDropHandlers(discardDiv);
        }

        reconcileStackSlot(stackDiv, player);
        reconcileDiscardSlot(discardDiv, player);

        if (!isMe) {
            reconcileCpuHand(seatDiv, player.handSize || 0);
        } else {
            reconcileCpuHand(seatDiv, 0);
        }
    });

    // Reconcile human hand in place
    const myHand = (me && Array.isArray(me.hand)) ? me.hand : [];
    const canDragCard = canActOnHandCards(state, isHistoryFrame);
    while (humanHandContainer.children.length > myHand.length) {
        humanHandContainer.lastElementChild.remove();
    }
    while (humanHandContainer.children.length < myHand.length) {
        humanHandContainer.appendChild(createHandCardElement());
    }
    myHand.forEach((card, cardIndex) => {
        const cardDiv = humanHandContainer.children[cardIndex];
        cardDiv.dataset.cardIndex = String(cardIndex);
        cardDiv.dataset.suit = card.suit;
        cardDiv.dataset.rank = card.rank;
        cardDiv.style.setProperty('--i', String(cardIndex));
        cardDiv.style.setProperty('--total', String(myHand.length));
        if (cardDiv.draggable !== canDragCard) {
            cardDiv.draggable = canDragCard;
        }
        const img = cardDiv.querySelector('img');
        setCardImgSource(img, card.suit, card.rank);
    });

    if (isHistoryFrame || isViewingHistory) {
        selectedHandCardIdx = null;
        selectedHandCardKey = null;
    }
    syncSelectedHandCardUI();

    // Run move animations after DOM seats are reconciled so bounding rects always exist
    if (shouldAnimateMove && prevMoveMessage) {
        if (prevMoveMessage.includes(' drew a card.')) {
            triggerDrawAnimation(prevMoveMessage.split(' drew')[0]);
        } else if (prevMoveMessage.includes(' played ')) {
            triggerPlayAnimation(prevMoveMessage.split(' played ')[0]);
        } else if (prevMoveMessage.includes(' discarded ')) {
            triggerDiscardAnimation(prevMoveMessage.split(' discarded ')[0]);
        } else if (
            prevMoveMessage.includes(' ruined ') ||
            prevMoveMessage.includes(' stole ') ||
            prevMoveMessage.includes(' took ') ||
            prevMoveMessage.includes(' used ') ||
            prevMoveMessage.includes(' recovered ') ||
            prevMoveMessage.includes(' returned a discard to hand') ||
            prevMoveMessage.includes(' returned discards to stack')
        ) {
            const actionPlayer = (state.players || []).find(p => prevMoveMessage.startsWith(p.name));
            if (actionPlayer) {
                triggerEffectAnimation(actionPlayer.name, prevMoveMessage);
            }
        }
    }
}

function handleActionResponse(res, fallbackEl) {
    if (res && res.status === 'error') {
        showActionErrorToast(res.error || res.message || 'Action not allowed.', fallbackEl);
    }
    if (res && res.state) {
        applyIncomingState(res.state);
        return;
    }
    return fetchGameState({ force: true });
}

function drawCard() {
    const playerId = myPlayerId || (window.currentGameState && window.currentGameState.yourPlayerId) || null;
    const gameId = currentGameId || (window.currentGameState && window.currentGameState.gameId) || null;
    if (isViewingHistory || actionInFlight || !playerId || !gameId) return;
    resetDragState();
    clearSelectedHandCard();
    actionInFlight = true;
    fetch(`/api/draw?player=${encodeURIComponent(playerId)}&${browserParam()}${gameParam(gameId)}`, {
        method: 'POST',
        cache: 'no-store'
    })
        .then(r => r.json().catch(() => null))
        .then(res => handleActionResponse(res, document.getElementById('deckPile')))
        .catch(() => fetchGameState({ force: true }))
        .finally(() => {
            actionInFlight = false;
        });
}

function playCard(cardIndex) {
    if (isViewingHistory || actionInFlight || !myPlayerId || !currentGameId) return;
    resetDragState();
    clearSelectedHandCard();

    const state = window.currentGameState;
    let cardIdentityQuery = '';
    let shakeEl = document.getElementById('myStackSlot');
    if (state && Array.isArray(state.players)) {
        const me = state.players.find(p => p.id === myPlayerId);
        if (me && me.hand && me.hand[cardIndex]) {
            const card = me.hand[cardIndex];
            if (card.rank === 'JOKER') {
                showJokerModal(cardIndex);
                return;
            }
            cardIdentityQuery = `&cardsuit=${encodeURIComponent(card.suit)}&cardrank=${encodeURIComponent(card.rank)}`;
        }
    }

    actionInFlight = true;
    fetch(`/api/play?player=${encodeURIComponent(myPlayerId)}&cardidx=${encodeURIComponent(cardIndex)}${cardIdentityQuery}&${browserParam()}${gameParam()}`, {
        method: 'POST',
        cache: 'no-store'
    })
        .then(r => r.json().catch(() => null))
        .then(res => handleActionResponse(res, shakeEl))
        .catch(() => fetchGameState({ force: true }))
        .finally(() => {
            actionInFlight = false;
        });
}

function playJoker(cardIndex, jokerVal) {
    const modal = document.getElementById('jokerModal');
    if (modal) modal.style.display = 'none';
    if (!myPlayerId || !currentGameId || actionInFlight) return;
    resetDragState();
    let cardIdentityQuery = '';
    const state = window.currentGameState;
    if (state && Array.isArray(state.players)) {
        const me = state.players.find(p => p.id === myPlayerId);
        if (me && me.hand && me.hand[cardIndex]) {
            const card = me.hand[cardIndex];
            cardIdentityQuery = `&cardsuit=${encodeURIComponent(card.suit)}&cardrank=${encodeURIComponent(card.rank)}`;
        }
    }
    actionInFlight = true;
    fetch(`/api/play?player=${encodeURIComponent(myPlayerId)}&cardidx=${encodeURIComponent(cardIndex)}&jokerval=${encodeURIComponent(jokerVal)}${cardIdentityQuery}&${browserParam()}${gameParam()}`, {
        method: 'POST',
        cache: 'no-store'
    })
        .then(r => r.json().catch(() => null))
        .then(res => handleActionResponse(res, document.getElementById('myStackSlot')))
        .catch(() => fetchGameState({ force: true }))
        .finally(() => {
            actionInFlight = false;
        });
}

function showJokerModal(cardIndex) {
    let modal = document.getElementById('jokerModal');
    if (!modal) {
        modal = document.createElement('div');
        modal.id = 'jokerModal';
        modal.className = 'modal-overlay';
        modal.style.zIndex = '10000';
        modal.style.display = 'none';

        const content = document.createElement('div');
        content.id = 'jokerModalContent';
        content.className = 'modal-content joker-modal-card';

        modal.appendChild(content);
        document.body.appendChild(modal);
    }

    const state = window.currentGameState;
    const me = state && Array.isArray(state.players) ? state.players.find(p => p.id === myPlayerId) : null;
    if (!me) return;
    const topCard = me.stack && me.stack.length > 0 ? me.stack[0] : null;

    const allRanks = ['THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE', 'TEN', 'JACK', 'QUEEN'];
    let validRanks = allRanks;

    if (topCard) {
        const topRank = getEffectiveCardRank(topCard, me.jokerVal) || topCard.rank;
        const rankMap = RANK_MAP_NUM;
        const tOrd = rankMap[topRank];
        validRanks = [];
        if (tOrd !== undefined) {
            const up = tOrd + 1;
            const down = tOrd - 1;
            if (up <= 11 && up >= 2) {
                validRanks.push(Object.keys(rankMap).find(key => rankMap[key] === up));
            }
            if (down <= 11 && down >= 2) {
                validRanks.push(Object.keys(rankMap).find(key => rankMap[key] === down));
            }
        }
    }

    let html = `<div class="effect-badge">Wild Card</div>`;
    html += `<h2 class="effect-title">Select Joker Value</h2>`;
    html += `<p class="effect-subtitle">Choose which rank this Joker represents on your stack.</p>`;
    html += `<div class="joker-ranks-grid">`;

    validRanks.forEach(rank => {
        html += `<button type="button" class="joker-rank-btn" onclick="playJoker(${cardIndex}, '${rank}')">${rank}</button>`;
    });

    html += `</div>`;
    html += `<button type="button" class="btn-ghost" onclick="document.getElementById('jokerModal').style.display='none'">Cancel</button>`;

    document.getElementById('jokerModalContent').innerHTML = html;
    modal.style.display = 'flex';
}

function discardCard(cardIndex) {
    if (isViewingHistory || actionInFlight || !myPlayerId || !currentGameId) return;
    resetDragState();
    clearSelectedHandCard();
    let cardIdentityQuery = '';
    const state = window.currentGameState;
    if (state && Array.isArray(state.players)) {
        const me = state.players.find(p => p.id === myPlayerId);
        if (me && me.hand && me.hand[cardIndex]) {
            const card = me.hand[cardIndex];
            cardIdentityQuery = `&cardsuit=${encodeURIComponent(card.suit)}&cardrank=${encodeURIComponent(card.rank)}`;
        }
    }
    actionInFlight = true;
    fetch(`/api/discard?player=${encodeURIComponent(myPlayerId)}&cardidx=${encodeURIComponent(cardIndex)}${cardIdentityQuery}&${browserParam()}${gameParam()}`, {
        method: 'POST',
        cache: 'no-store'
    })
        .then(r => r.json().catch(() => null))
        .then(res => handleActionResponse(res, document.getElementById('myDiscardSlot')))
        .catch(() => fetchGameState({ force: true }))
        .finally(() => {
            actionInFlight = false;
        });
}

function skipTurn() {
    if (isViewingHistory || actionInFlight || !myPlayerId || !currentGameId) return;
    resetDragState();
    clearSelectedHandCard();
    actionInFlight = true;
    fetch(`/api/skip?player=${encodeURIComponent(myPlayerId)}&${browserParam()}${gameParam()}`, {
        method: 'POST',
        cache: 'no-store'
    })
        .then(r => r.json().catch(() => null))
        .then(res => handleActionResponse(res, document.getElementById('skipButton')))
        .catch(() => fetchGameState({ force: true }))
        .finally(() => {
            actionInFlight = false;
        });
}

function returnToHome() {
    const gameOverModal = document.getElementById('gameOverModal');
    if (gameOverModal) gameOverModal.style.display = 'none';
    quitGame();
}

function closeGameOverModal() {
    hasClosedGameOverModal = true;
    const gameOverModal = document.getElementById('gameOverModal');
    if (gameOverModal) gameOverModal.style.display = 'none';
}

document.addEventListener('visibilitychange', () => {
    if (!document.hidden) {
        fetchGameState({ force: true });
    }
});

// Pre-populate saved name, load card asset pack, and start polling
(function init() {
    const savedName = safeGetStorage('aces_player_name');
    const nameInput = document.getElementById('playerNameInput');
    if (savedName && nameInput && !nameInput.value) {
        nameInput.value = savedName;
    }
    updateOfferBuilderUI(null);
    loadCardAssetPack();
    fetchGameState();
})();

function getOpponents(state) {
    return (state.players || []).filter(p => p.id !== myPlayerId);
}

let queenSelectionState = {
    moveCount: null,
    step: 'pick', // 'pick' | 'order'
    keepIndices: [],
    putBackIndices: []
};

function getQueenCounts(state) {
    const effect = state && state.effectState;
    const cards = (effect && effect.cards) || [];
    const totalPlayers = (state && Array.isArray(state.players) && state.players.length) || 2;
    const keepCount = Math.min(
        (effect && typeof effect.keepCount === 'number' && effect.keepCount > 0)
            ? effect.keepCount
            : Math.max(1, Math.floor(totalPlayers / 2)),
        cards.length
    );
    const putBackCount = Math.max(0, cards.length - keepCount);
    return { cards, keepCount, putBackCount };
}

function toggleQueenKeepCard(idx) {
    const state = window.currentGameState;
    if (!state || !state.effectState || state.effectState.type !== 'QUEEN') return;
    const { keepCount } = getQueenCounts(state);
    const pos = queenSelectionState.keepIndices.indexOf(idx);
    if (pos !== -1) {
        queenSelectionState.keepIndices.splice(pos, 1);
    } else if (keepCount === 1) {
        queenSelectionState.keepIndices = [idx];
    } else if (queenSelectionState.keepIndices.length < keepCount) {
        queenSelectionState.keepIndices.push(idx);
    }
    renderQueenModalContent(state);
}

function proceedQueenOrderStep() {
    const state = window.currentGameState;
    if (!state || !state.effectState || state.effectState.type !== 'QUEEN') return;
    const { cards, keepCount } = getQueenCounts(state);
    if (queenSelectionState.keepIndices.length !== keepCount) return;
    queenSelectionState.putBackIndices = cards
        .map((_, idx) => idx)
        .filter(idx => !queenSelectionState.keepIndices.includes(idx));
    queenSelectionState.step = 'order';
    renderQueenModalContent(state);
}

function backToQueenPickStep() {
    const state = window.currentGameState;
    if (!state || !state.effectState || state.effectState.type !== 'QUEEN') return;
    queenSelectionState.step = 'pick';
    renderQueenModalContent(state);
}

function moveQueenPutBack(pos, delta) {
    const state = window.currentGameState;
    if (!state || !state.effectState || state.effectState.type !== 'QUEEN') return;
    const arr = queenSelectionState.putBackIndices;
    const newPos = pos + delta;
    if (newPos < 0 || newPos >= arr.length) return;
    const temp = arr[pos];
    arr[pos] = arr[newPos];
    arr[newPos] = temp;
    renderQueenModalContent(state);
}

function confirmQueenSelection() {
    const state = window.currentGameState;
    if (!state || !state.effectState || state.effectState.type !== 'QUEEN') return;
    const { cards, keepCount } = getQueenCounts(state);
    if (queenSelectionState.keepIndices.length !== keepCount) return;
    const keepIndices = queenSelectionState.keepIndices.slice();
    const putBackIndices = (queenSelectionState.step === 'order' && queenSelectionState.putBackIndices.length === cards.length - keepCount)
        ? queenSelectionState.putBackIndices.slice()
        : cards.map((_, idx) => idx).filter(idx => !keepIndices.includes(idx));
    resolveEffect({ keepIndices, putBackIndices });
}

function renderQueenModalContent(state) {
    const content = document.getElementById('effectModalContent');
    if (!content) return;
    const { cards, keepCount, putBackCount } = getQueenCounts(state);
    let html = `<div class="effect-badge">Card Ability</div>`;
    html += `<h2 class="effect-title">QUEEN</h2>`;

    if (queenSelectionState.step === 'order' && putBackCount >= 2) {
        html += `<p class="effect-subtitle">Arrange the <strong>${putBackCount}</strong> cards returning to the top of the draw pile (<strong>#1</strong> is on top and drawn next).</p>`;
        html += `<div class="effect-cards-grid" id="queenOrderContainer">`;
        queenSelectionState.putBackIndices.forEach((cardIdx, pos) => {
            const c = cards[cardIdx];
            if (!c) return;
            const isTop = pos === 0;
            const posLabel = isTop ? '#1 TOP (Next Draw)' : `#${pos + 1}`;
            const leftDisabled = pos === 0 ? 'disabled' : '';
            const rightDisabled = pos === queenSelectionState.putBackIndices.length - 1 ? 'disabled' : '';
            html += `<div class="queen-order-card">
                <span class="queen-order-pos${isTop ? ' is-top' : ''}">${posLabel}</span>
                <img src="${getCardImagePath(c.suit, c.rank)}" data-logical-src="${getCardLogicalPath(c.suit, c.rank)}" alt="${escapeHtml(c.rank)}" />
                <div class="queen-move-controls">
                    <button type="button" class="btn-cool queen-move-btn" ${leftDisabled} onclick="moveQueenPutBack(${pos}, -1)" title="Move closer to top">&larr;</button>
                    <button type="button" class="btn-cool queen-move-btn" ${rightDisabled} onclick="moveQueenPutBack(${pos}, 1)" title="Move deeper into deck">&rarr;</button>
                </div>
            </div>`;
        });
        html += `</div>`;
        html += `<div class="queen-modal-actions">
            <button type="button" class="btn-cool" onclick="backToQueenPickStep()">&larr; Change Kept</button>
            <button type="button" class="btn-accent" onclick="confirmQueenSelection()">Confirm Order</button>
        </div>`;
    } else {
        const selectedCount = queenSelectionState.keepIndices.length;
        html += `<p class="effect-subtitle">Fortune Seer — peeked at <strong>${cards.length}</strong> cards. Select <strong>${keepCount}</strong> card${keepCount === 1 ? '' : 's'} to keep in your hand (${selectedCount}/${keepCount} selected).</p>`;
        html += `<div class="effect-cards-grid" id="queenCardsContainer">`;
        cards.forEach((c, idx) => {
            const isSelected = queenSelectionState.keepIndices.includes(idx);
            const isMaxed = keepCount > 1 && selectedCount >= keepCount && !isSelected;
            html += `<div class="queen-pick-card${isSelected ? ' selected' : ''}${isMaxed ? ' maxed' : ''}" onclick="toggleQueenKeepCard(${idx})">
                <span class="queen-keep-badge">${isSelected ? 'KEEP' : '&nbsp;'}</span>
                <img src="${getCardImagePath(c.suit, c.rank)}" data-logical-src="${getCardLogicalPath(c.suit, c.rank)}" alt="${escapeHtml(c.rank)}" />
            </div>`;
        });
        html += `</div>`;
        const canProceed = selectedCount === keepCount;
        html += `<div class="queen-modal-actions">`;
        if (putBackCount <= 1) {
            html += `<button type="button" class="btn-accent" ${canProceed ? '' : 'disabled'} onclick="confirmQueenSelection()">Confirm Selection</button>`;
        } else {
            html += `<button type="button" class="btn-accent" ${canProceed ? '' : 'disabled'} onclick="proceedQueenOrderStep()">Next: Order ${putBackCount} Cards Back &rarr;</button>`;
        }
        html += `</div>`;
    }

    content.innerHTML = html;
}

function resolveEffect(payload) {
    if (!myPlayerId || !currentGameId || actionInFlight) return;
    resetDragState();
    actionInFlight = true;
    fetch(`/api/resolve-effect?${browserParam()}${gameParam()}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ player: myPlayerId, browserId: MY_BROWSER_ID, gameId: currentGameId, ...payload })
    })
        .then(r => r.json().catch(() => null))
        .then(res => {
            if (res && res.status === 'error') {
                // Keep effect modal open so the player can pick a valid option
                showActionErrorToast(res.error || res.message || 'Invalid selection.', document.getElementById('effectModalContent'));
                if (res.state) {
                    applyIncomingState(res.state);
                }
                return;
            }
            const effectModal = document.getElementById('effectModal');
            if (effectModal) effectModal.style.display = 'none';
            lastEffectModalSig = null;
            sevenSelectedIdx = null;
            jokerDiscardSelected = [];
            queenSelectionState.moveCount = null;
            queenSelectionState.step = 'pick';
            queenSelectionState.keepIndices = [];
            queenSelectionState.putBackIndices = [];
            if (res && res.state) {
                applyIncomingState(res.state);
                return;
            }
            return fetchGameState({ force: true });
        })
        .catch(() => fetchGameState({ force: true }))
        .finally(() => {
            actionInFlight = false;
        });
}

function isAdjacentRankStr(rankA, rankB) {
    if (!rankA || !rankB || rankA === 'ACE') return false;
    const a = RANK_MAP_NUM[rankA];
    const b = RANK_MAP_NUM[rankB];
    if (a === undefined || b === undefined) return false;
    return Math.abs(a - b) === 1 || (a === 0 && b === 12) || (a === 12 && b === 0);
}

function canJokerStackOrder(topCard, topJokerVal, firstC, secondC) {
    if (!firstC || !secondC) return false;
    const firstIsJ = firstC.rank === 'JOKER';
    const secondIsJ = secondC.rank === 'JOKER';
    if (!topCard && (firstIsJ || firstC.rank === 'ACE')) return false;
    const topEff = topCard ? getEffectiveCardRank(topCard, topJokerVal) : null;
    const firstCands = firstIsJ ? VALID_JOKER_RANKS : [firstC.rank];
    const secondCands = secondIsJ ? VALID_JOKER_RANKS : [secondC.rank];
    for (const fRank of firstCands) {
        if (topCard && !isAdjacentRankStr(topEff, fRank)) continue;
        for (const sRank of secondCands) {
            if (isAdjacentRankStr(fRank, sRank)) return true;
        }
    }
    return false;
}

function canJokerStackPair(topCard, topJokerVal, c1, c2) {
    return canJokerStackOrder(topCard, topJokerVal, c1, c2) ||
        canJokerStackOrder(topCard, topJokerVal, c2, c1);
}

function topFourInOrder(stack) {
    if (!stack || stack.length < 4) return false;
    const nonJokers = [];
    for (let i = 0; i < 4; i++) {
        const effRank = getEffectiveCardRank(stack[i], null);
        if (effRank && RANK_MAP_NUM[effRank] !== undefined) {
            nonJokers.push({ i: i, ord: RANK_MAP_NUM[effRank] });
        }
    }
    if (nonJokers.length < 2) return true;
    let isUp = true;
    let isDown = true;
    const firstNj = nonJokers[0];
    for (let k = 1; k < nonJokers.length; k++) {
        const nj = nonJokers[k];
        const diffIdx = nj.i - firstNj.i;
        const diffOrd = firstNj.ord - nj.ord;
        if (((diffOrd % 13) + 13) % 13 !== diffIdx % 13) isUp = false;
        if (((diffOrd % 13) + 13) % 13 !== ((-diffIdx % 13) + 13) % 13) isDown = false;
    }
    return isUp || isDown;
}

function formatCardShort(card, fallbackJokerVal) {
    if (!card) return '';
    if (card.rank === 'JOKER') {
        const eff = card.jokerAs || fallbackJokerVal || null;
        return eff ? `★=${formatRankShort(eff)}` : '★';
    }
    const rankShort = RANK_SHORT_MAP[card.rank] || String(card.rank || '');
    const suitShort = {
        SPADES: '♠', HEARTS: '♥', DIAMONDS: '♦', CLUBS: '♣'
    }[card.suit] || '';
    return `${rankShort}${suitShort}`;
}

function selectSevenCard(idx) {
    sevenSelectedIdx = idx;
    document.querySelectorAll('.seven-card').forEach(el => {
        el.classList.toggle('selected', parseInt(el.dataset.idx, 10) === idx);
    });
    document.querySelectorAll('.seven-target-btn').forEach(btn => {
        btn.disabled = false;
    });
    const promptEl = document.getElementById('sevenTargetPrompt');
    if (promptEl) {
        promptEl.textContent = 'Tap an opponent below to sabotage their stack';
    }
}

function toggleJokerDiscardCard(realIdx) {
    const pos = jokerDiscardSelected.indexOf(realIdx);
    if (pos !== -1) {
        jokerDiscardSelected.splice(pos, 1);
    } else if (jokerDiscardSelected.length < 2) {
        jokerDiscardSelected.push(realIdx);
    } else {
        // Keep max 2 selected; replace the oldest choice for smooth tapping
        jokerDiscardSelected.shift();
        jokerDiscardSelected.push(realIdx);
    }
    if (window.currentGameState && window.currentGameState.effectState && window.currentGameState.effectState.type === 'JOKER') {
        renderEffectModal(window.currentGameState);
    }
}

function renderEffectModal(state) {
    const effect = state.effectState;
    const content = document.getElementById('effectModalContent');
    const opps = getOpponents(state);
    const me = (state.players || []).find(p => p.id === myPlayerId);

    let html = `<div class="effect-badge">Card Ability</div>`;
    html += `<h2 class="effect-title">${escapeHtml(effect.type)}</h2>`;

    if (effect.type === 'SEVEN') {
        const myHand = (me && me.hand) || [];
        const validIndices = [];
        myHand.forEach((c, idx) => {
            if (c.rank !== 'ACE' && c.rank !== 'JOKER') validIndices.push(idx);
        });
        if (validIndices.length === 1) {
            sevenSelectedIdx = validIndices[0];
        } else if (sevenSelectedIdx === null || !validIndices.includes(sevenSelectedIdx)) {
            sevenSelectedIdx = null;
        }
        html += `<p class="effect-subtitle">Select a card from your hand (no Ace or Joker), then tap an opponent to place it on their stack.</p>`;
        html += `<div class="effect-cards-grid">`;
        myHand.forEach((c, idx) => {
            const blocked = c.rank === 'ACE' || c.rank === 'JOKER';
            if (blocked) {
                html += `<img src="${getCardImagePath(c.suit, c.rank)}" data-logical-src="${getCardLogicalPath(c.suit, c.rank)}" class="effect-card-choice seven-card disabled-card" title="Cannot give Ace or Joker" />`;
            } else {
                const selCls = sevenSelectedIdx === idx ? ' selected' : '';
                html += `<img src="${getCardImagePath(c.suit, c.rank)}" data-logical-src="${getCardLogicalPath(c.suit, c.rank)}" data-idx="${idx}" class="effect-card-choice seven-card${selCls}" onclick="selectSevenCard(${idx})" />`;
            }
        });
        html += `</div>`;
        if (validIndices.length === 0 || opps.length === 0) {
            html += `<p class="effect-subtitle">No eligible cards or opponents available.</p>`;
            html += `<button type="button" class="btn-accent" onclick="resolveEffect({choice: 'SKIP'})">Continue</button>`;
        } else {
            html += `<p id="sevenTargetPrompt" class="field-label" style="text-align:center;">${sevenSelectedIdx !== null ? 'Tap an opponent below to sabotage their stack' : 'Choose a card above first'}</p>`;
            html += `<div class="effect-cards-grid" style="margin-top:0.5rem;">`;
            opps.forEach(opp => {
                const topCard = (opp.stack && opp.stack[0]) || opp.topStack || null;
                const sLen = typeof opp.stackSize === 'number' ? opp.stackSize : ((opp.stack && opp.stack.length) || 0);
                const stackMeta = topCard ? ` · ${formatCardShort(topCard, opp.jokerVal)} (${sLen})` : ' · Empty';
                const btnDisabled = sevenSelectedIdx === null ? 'disabled' : '';
                html += `<button type="button" ${btnDisabled} onclick="if(sevenSelectedIdx!==null) resolveEffect({targetId: '${escapeHtml(opp.id)}', cardIdx: sevenSelectedIdx})" class="btn-accent seven-target-btn">${escapeHtml(opp.name)}<span class="btn-submeta">${escapeHtml(stackMeta)}</span></button>`;
            });
            html += `</div>`;
        }
    }
    else if (effect.type === 'EIGHT') {
        html += `<p class="effect-subtitle">Steal a random card from an opponent's hand, top stack, or top discard.</p>`;
        html += `<div class="effect-target-list">`;
        let anyEnabled = false;
        opps.forEach(opp => {
            const hLen = opp.handSize || 0;
            const sLen = typeof opp.stackSize === 'number' ? opp.stackSize : ((opp.stack && opp.stack.length) || 0);
            const dLen = (opp.discardPile && opp.discardPile.length) || 0;
            const topStack = (opp.stack && opp.stack[0]) || opp.topStack || null;
            const topDisc = (opp.discardPile && opp.discardPile[0]) || null;
            const handDisabled = hLen <= 0 ? 'disabled' : '';
            const stackDisabled = sLen <= 1 ? 'disabled' : '';
            const discardDisabled = dLen === 0 ? 'disabled' : '';
            if (hLen > 0 || sLen > 1 || dLen > 0) anyEnabled = true;
            const stackLabel = topStack && sLen > 0 ? `Stack (${formatCardShort(topStack, opp.jokerVal)}·${sLen})` : `Stack (${sLen})`;
            const discLabel = topDisc ? `Discard (${formatCardShort(topDisc)})` : 'Discard (0)';
            html += `<div class="effect-target-row">
                <span class="effect-target-name">${escapeHtml(opp.name)}</span>
                <div class="effect-target-actions">
                    <button type="button" class="btn-cool" ${handDisabled} onclick="resolveEffect({targetId: '${escapeHtml(opp.id)}', choice: 'HAND'})">Hand (${hLen})</button>
                    <button type="button" class="btn-accent" ${stackDisabled} onclick="resolveEffect({targetId: '${escapeHtml(opp.id)}', choice: 'STACK'})">${escapeHtml(stackLabel)}</button>
                    <button type="button" class="btn-cool" ${discardDisabled} onclick="resolveEffect({targetId: '${escapeHtml(opp.id)}', choice: 'DISCARD'})">${escapeHtml(discLabel)}</button>
                </div>
            </div>`;
        });
        html += `</div>`;
        if (!anyEnabled) {
            html += `<div style="margin-top:1rem;"><button type="button" class="btn-accent" onclick="resolveEffect({choice: 'SKIP'})">No Valid Targets — Continue</button></div>`;
        }
    }
    else if (effect.type === 'TEN') {
        html += `<p class="effect-subtitle">Take the top 3 cards from an opponent's stack (requires at least 4 cards in order).</p>`;
        html += `<div class="effect-target-list">`;
        let anyEnabled = false;
        opps.forEach(opp => {
            const sLen = typeof opp.stackSize === 'number' ? opp.stackSize : ((opp.stack && opp.stack.length) || 0);
            const topStack = (opp.stack && opp.stack[0]) || opp.topStack || null;
            const validTarget = topFourInOrder(opp.stack);
            if (validTarget) anyEnabled = true;
            const stackDisabled = !validTarget ? 'disabled' : '';
            const meta = topStack ? ` (${formatCardShort(topStack, opp.jokerVal)} · ${sLen})` : ` (${sLen})`;
            html += `<div class="effect-target-row">
                <span class="effect-target-name">${escapeHtml(opp.name)}</span>
                <div class="effect-target-actions">
                    <button type="button" class="btn-accent" ${stackDisabled} onclick="resolveEffect({targetId: '${escapeHtml(opp.id)}', choice: 'STACK'})">Take 3${escapeHtml(meta)}</button>
                </div>
            </div>`;
        });
        html += `</div>`;
        if (!anyEnabled) {
            html += `<div style="margin-top:1rem;"><button type="button" class="btn-accent" onclick="resolveEffect({choice: 'SKIP'})">No Valid Targets — Continue</button></div>`;
        }
    }
    else if (effect.type === 'QUEEN') {
        if (queenSelectionState.moveCount !== state.moveCount) {
            queenSelectionState.moveCount = state.moveCount;
            queenSelectionState.step = 'pick';
            queenSelectionState.keepIndices = [];
            queenSelectionState.putBackIndices = [];
        }
        renderQueenModalContent(state);
        return;
    }
    else if (effect.type === 'JOKER') {
        const myDiscard = (me && me.discardPile) || [];
        // Exclude index 0 (the Joker just discarded to trigger this ability)
        const priorDiscards = myDiscard.slice(1);
        jokerDiscardSelected = jokerDiscardSelected.filter(idx => idx >= 1 && idx < myDiscard.length);
        html += `<p class="effect-subtitle">Select <strong>1 prior discard</strong> to return to your hand, or <strong>2 sequential cards</strong> to play onto your stack.</p>`;
        if (priorDiscards.length === 0) {
            html += `<p class="effect-subtitle">No prior cards in your discard pile.</p>`;
            html += `<button type="button" class="btn-accent" onclick="resolveEffect({choice: 'SKIP'})">Continue</button>`;
        } else {
            html += `<div class="effect-cards-grid">`;
            priorDiscards.forEach((c, offset) => {
                const realIdx = offset + 1;
                const selPos = jokerDiscardSelected.indexOf(realIdx);
                const isSelected = selPos !== -1;
                html += `<div class="queen-pick-card${isSelected ? ' selected' : ''}" onclick="toggleJokerDiscardCard(${realIdx})">
                    <span class="queen-keep-badge">${isSelected ? `#${selPos + 1}` : '&nbsp;'}</span>
                    <img src="${getCardImagePath(c.suit, c.rank)}" data-logical-src="${getCardLogicalPath(c.suit, c.rank)}" alt="${escapeHtml(c.rank)}" />
                </div>`;
            });
            html += `</div>`;
            if (jokerDiscardSelected.length === 1) {
                const idx1 = jokerDiscardSelected[0];
                html += `<div class="queen-modal-actions">
                    <button type="button" class="btn-accent" onclick="resolveEffect({choice: 'HAND', cardIdx1: ${idx1}})">Return 1 Card to Hand</button>
                    <button type="button" class="btn-ghost" onclick="resolveEffect({choice: 'SKIP'})">Skip</button>
                </div>`;
            } else if (jokerDiscardSelected.length === 2) {
                const [idx1, idx2] = jokerDiscardSelected;
                const topCard = (me && me.stack && me.stack.length > 0) ? me.stack[0] : null;
                const validStackPair = canJokerStackPair(topCard, me ? me.jokerVal : null, myDiscard[idx1], myDiscard[idx2]);
                if (!validStackPair) {
                    html += `<p class="effect-subtitle" style="margin-bottom:0.7rem;color:#fca5a5;">Cards moved to stack must connect sequentially to your stack top.</p>`;
                }
                html += `<div class="queen-modal-actions">
                    <button type="button" class="btn-accent" ${validStackPair ? '' : 'disabled'} onclick="resolveEffect({choice: 'STACK', cardIdx1: ${idx1}, cardIdx2: ${idx2}})">Move 2 Cards to Stack</button>
                    <button type="button" class="btn-ghost" onclick="resolveEffect({choice: 'SKIP'})">Skip</button>
                </div>`;
            } else {
                html += `<div class="queen-modal-actions">
                    <button type="button" class="btn-accent" disabled>Select 1 or 2 Cards</button>
                    <button type="button" class="btn-ghost" onclick="resolveEffect({choice: 'SKIP'})">Skip</button>
                </div>`;
            }
        }
    }

    content.innerHTML = html;
}

function createConfetti() {
    const container = document.getElementById('confettiContainer');
    if (!container) return;
    const colors = ['#ffd166', '#fbbf24', '#f59e0b', '#f97316', '#ea580c', '#38bdf8', '#7dd3fc', '#f0f9ff'];
    for (let i = 0; i < 100; i++) {
        const confetti = document.createElement('div');
        confetti.className = 'confetti';
        confetti.style.left = Math.random() * 100 + '%';
        confetti.style.backgroundColor = colors[Math.floor(Math.random() * colors.length)];
        confetti.style.width = (Math.random() * 10 + 5) + 'px';
        confetti.style.height = (Math.random() * 15 + 10) + 'px';
        confetti.style.animationDuration = (Math.random() * 2 + 2) + 's';
        confetti.style.animationDelay = (Math.random() * 0.5) + 's';
        container.appendChild(confetti);

        setTimeout(() => confetti.remove(), 3000);
    }
}

function triggerDrawAnimation(playerName) {
    const state = window.currentGameState;
    if (!state) return;

    const speed = getGameSpeedSeconds();
    const animDurationMs = Math.max(80, Math.min(800, speed * 1000 * 0.5));
    const animDurationSec = animDurationMs / 1000;

    const deck = document.getElementById('deckPile');
    if (!deck) return;
    const deckRect = deck.getBoundingClientRect();

    const player = (state.players || []).find(p => p.name === playerName);
    if (!player) return;

    let targetX, targetY;
    if (myPlayerId && player.id === myPlayerId) {
        const humanArea = document.getElementById('humanHandContainer');
        if (!humanArea) return;
        const rect = humanArea.getBoundingClientRect();
        targetX = rect.left + rect.width / 2;
        targetY = rect.top + rect.height / 2;
    } else {
        const seat = document.getElementById('playerSeat-' + player.id);
        if (!seat) return;
        const seatRect = seat.getBoundingClientRect();
        targetX = seatRect.left + seatRect.width / 2;
        targetY = seatRect.top + seatRect.height / 2;
    }

    const card = document.createElement('div');
    card.className = 'flying-card-ghost';
    card.style.transition = `transform ${animDurationSec}s ease-out, opacity ${animDurationSec}s ease-out`;
    card.style.transform = `translate3d(${Math.round(deckRect.left)}px, ${Math.round(deckRect.top)}px, 0)`;
    card.innerHTML = `<img src="${CARD_BACK_SRC}" alt="" />`;
    document.body.appendChild(card);

    requestAnimationFrame(() => {
        card.style.transform = `translate3d(${Math.round(targetX - 30)}px, ${Math.round(targetY - 42)}px, 0) scale(0.5)`;
        card.style.opacity = '0';
    });

    setTimeout(() => card.remove(), animDurationMs + 80);
}

function triggerPlayAnimation(playerName) {
    const state = window.currentGameState;
    if (!state) return;

    const speed = getGameSpeedSeconds();
    const animDurationMs = Math.max(80, Math.min(800, speed * 1000 * 0.5));
    const animDurationSec = animDurationMs / 1000;

    const player = (state.players || []).find(p => p.name === playerName);
    if (!player) return;

    let startX, startY;
    if (myPlayerId && player.id === myPlayerId) {
        const humanArea = document.getElementById('humanHandContainer');
        if (!humanArea) return;
        const rect = humanArea.getBoundingClientRect();
        startX = rect.left + rect.width / 2;
        startY = rect.top + rect.height / 2;
    } else {
        const seat = document.getElementById('playerSeat-' + player.id);
        if (!seat) return;
        const rect = seat.getBoundingClientRect();
        startX = rect.left + rect.width / 2;
        startY = rect.top + rect.height / 2;
    }

    const destEl = (myPlayerId && player.id === myPlayerId)
        ? document.getElementById('myStackSlot')
        : document.getElementById('playerSeat-' + player.id);
    const destRect = destEl ? destEl.getBoundingClientRect() : null;
    const endX = destRect ? (destRect.left + destRect.width / 2 - 30) : (window.innerWidth / 2 - 30);
    const endY = destRect ? (destRect.top + destRect.height / 2 - 42) : (window.innerHeight * 0.4 - 42);

    const card = document.createElement('div');
    card.className = 'flying-card-ghost';
    card.style.transition = `transform ${animDurationSec}s ease-out, opacity ${animDurationSec}s ease-out`;
    card.style.transform = `translate3d(${Math.round(startX - 30)}px, ${Math.round(startY - 42)}px, 0)`;
    card.innerHTML = `<img src="${CARD_BACK_SRC}" alt="" />`;
    document.body.appendChild(card);

    requestAnimationFrame(() => {
        card.style.transform = `translate3d(${Math.round(endX)}px, ${Math.round(endY)}px, 0) scale(1.15) rotate(8deg)`;
        card.style.opacity = '0';
    });
    setTimeout(() => card.remove(), animDurationMs + 80);
}

function triggerDiscardAnimation(playerName) {
    const state = window.currentGameState;
    if (!state) return;

    const speed = getGameSpeedSeconds();
    const animDurationMs = Math.max(80, Math.min(800, speed * 1000 * 0.5));
    const animDurationSec = animDurationMs / 1000;

    const player = (state.players || []).find(p => p.name === playerName);
    if (!player) return;

    let startX, startY;
    if (myPlayerId && player.id === myPlayerId) {
        const humanArea = document.getElementById('humanHandContainer');
        if (!humanArea) return;
        const rect = humanArea.getBoundingClientRect();
        startX = rect.left + rect.width / 2;
        startY = rect.top + rect.height / 2;
    } else {
        const seat = document.getElementById('playerSeat-' + player.id);
        if (!seat) return;
        const rect = seat.getBoundingClientRect();
        startX = rect.left + rect.width / 2;
        startY = rect.top + rect.height / 2;
    }

    const card = document.createElement('div');
    card.className = 'flying-card-ghost';
    card.style.transition = `transform ${animDurationSec}s ease-out, opacity ${animDurationSec}s ease-out`;
    card.style.transform = `translate3d(${Math.round(startX - 30)}px, ${Math.round(startY - 42)}px, 0)`;
    card.innerHTML = `<img src="${CARD_BACK_SRC}" alt="" />`;
    document.body.appendChild(card);

    requestAnimationFrame(() => {
        card.style.transform = `translate3d(${Math.round(startX - 50)}px, ${Math.round(startY + 50)}px, 0) scale(1.1) rotate(-15deg)`;
        card.style.opacity = '0';
    });
    setTimeout(() => card.remove(), animDurationMs + 80);
}

function triggerEffectAnimation(playerName, messageText) {
    document.querySelectorAll('.effect-toast').forEach(el => el.remove());
    const effectDiv = document.createElement('div');
    effectDiv.className = 'effect-toast';
    effectDiv.innerHTML = `<span class="effect-toast-icon" aria-hidden="true">✦</span><div>${escapeHtml(messageText)}</div>`;
    document.body.appendChild(effectDiv);

    requestAnimationFrame(() => {
        effectDiv.style.opacity = '1';
        effectDiv.style.transform = 'translate(-50%, 0) scale(1)';
    });

    const speed = getGameSpeedSeconds();
    const holdMs = Math.max(450, Math.min(1400, speed * 900));

    setTimeout(() => {
        effectDiv.style.opacity = '0';
        effectDiv.style.transform = 'translate(-50%, -10px) scale(1.06)';
    }, holdMs);
    setTimeout(() => effectDiv.remove(), holdMs + 320);
}
