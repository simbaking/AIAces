// app2.js

const MY_PLAYER_ID = 'p1'; // Hardcoded for this simple frontend
const CARD_BACK_SRC = '/images/cards/card-back.svg';

document.addEventListener('keydown', (e) => {
    const tag = e.target && e.target.tagName;
    if (e.key === 'ArrowLeft') {
        if (tag === 'INPUT' || tag === 'TEXTAREA') return;
        if (!window.currentGameState && !isViewingHistory) return;
        prevMove();
    } else if (e.key === 'ArrowRight') {
        if (tag === 'INPUT' || tag === 'TEXTAREA') return;
        if (!window.currentGameState && !isViewingHistory) return;
        nextMove();
    } else if (e.key === 'Escape') {
        closeRulesModal();
        const jokerModal = document.getElementById('jokerModal');
        if (jokerModal && jokerModal.style.display !== 'none') {
            jokerModal.style.display = 'none';
        }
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

function formatPlayerNameHtml(player) {
    if (player.id === MY_PLAYER_ID) {
        return `<span class="player-name">${escapeHtml(player.name)}</span><span class="you-chip">YOU</span>`;
    }
    const match = /^(.+?)\s*\((L\d+)\)$/.exec(player.name || '');
    if (match) {
        return `<span class="player-name">${escapeHtml(match[1])}</span><span class="level-chip">${escapeHtml(match[2])}</span>`;
    }
    return `<span class="player-name">${escapeHtml(player.name)}</span>`;
}

function selectCpuCount(count) {
    const parsed = Math.max(1, Math.min(5, parseInt(count, 10) || 2));
    const input = document.getElementById('cpuCountInput');
    if (input) input.value = String(parsed);
    document.querySelectorAll('.cpu-pill').forEach(btn => {
        const btnCount = parseInt(btn.getAttribute('data-count'), 10);
        btn.classList.toggle('active', btnCount === parsed);
    });
}

function openRulesModal() {
    const modal = document.getElementById('rulesModal');
    if (modal) modal.style.display = 'flex';
}

function closeRulesModal() {
    const modal = document.getElementById('rulesModal');
    if (modal) modal.style.display = 'none';
}

function getSeatPosition(idx, totalPlayers) {
    const presets = {
        2: [{ x: 50, y: 81.5 }, { x: 50, y: 15 }],
        3: [{ x: 50, y: 81.5 }, { x: 21, y: 27 }, { x: 79, y: 27 }],
        4: [{ x: 50, y: 81.5 }, { x: 17, y: 49 }, { x: 50, y: 15 }, { x: 83, y: 49 }],
        5: [{ x: 50, y: 81.5 }, { x: 19, y: 66 }, { x: 24, y: 23 }, { x: 76, y: 23 }, { x: 81, y: 66 }],
        6: [{ x: 50, y: 81.5 }, { x: 19, y: 67 }, { x: 23, y: 23 }, { x: 50, y: 15 }, { x: 77, y: 23 }, { x: 81, y: 67 }]
    };
    const preset = presets[totalPlayers];
    if (preset && preset[idx]) return preset[idx];
    const angleDeg = 90 + (360 / totalPlayers) * idx;
    const rad = angleDeg * (Math.PI / 180);
    return {
        x: 50 + Math.cos(rad) * 38,
        y: 50 + Math.sin(rad) * 35
    };
}

function getCardImagePath(suit, rank) {
    if (rank === 'JOKER') return '/images/cards/red_joker.png';
    const rankMap = {
        'ACE': 'ace', 'TWO': '2', 'THREE': '3', 'FOUR': '4', 'FIVE': '5',
        'SIX': '6', 'SEVEN': '7', 'EIGHT': '8', 'NINE': '9', 'TEN': '10',
        'JACK': 'jack', 'QUEEN': 'queen', 'KING': 'king'
    };
    const r = rankMap[rank] || rank.toLowerCase();
    const s = suit.toLowerCase();
    return `/images/cards/${r}_of_${s}.png`;
}

let isDragging = false;
let hasFiredConfetti = false;
let hasClosedGameOverModal = false;

let gameHistory = [];
let isViewingHistory = false;
let historyIndex = 0;
let stateGeneration = 0;

function resetGameUI() {
    cancelCpuTimer({ invalidateInFlight: true });
    window.currentGameState = null;
    gameHistory = [];
    isViewingHistory = false;
    historyIndex = 0;
    lastMoveCount = -1;
    hasFiredConfetti = false;
    hasClosedGameOverModal = false;
    isDragging = false;
    window.sevenCardIdx = undefined;

    const opponentsContainer = document.getElementById('opponentsContainer');
    if (opponentsContainer) opponentsContainer.innerHTML = '';

    const humanHandContainer = document.getElementById('humanHandContainer');
    if (humanHandContainer) humanHandContainer.innerHTML = '';

    const pokerTable = document.getElementById('poker-table');
    if (pokerTable) pokerTable.removeAttribute('data-players');

    const drawPileCount = document.getElementById('drawPileCount');
    if (drawPileCount) drawPileCount.textContent = '0';

    const bottomCardContainer = document.getElementById('bottomCardContainer');
    if (bottomCardContainer) bottomCardContainer.style.display = 'none';

    const bottomCardImg = document.getElementById('bottomCardImg');
    if (bottomCardImg) bottomCardImg.removeAttribute('src');

    const turnIndicator = document.getElementById('turnIndicator');
    if (turnIndicator) turnIndicator.textContent = '...';

    const turnDirBadge = document.getElementById('turnDirBadge');
    const turnDirIcon = document.getElementById('turnDirIcon');
    const turnDirText = document.getElementById('turnDirText');
    if (turnDirBadge) {
        turnDirBadge.className = 'turn-dir-badge cw';
        turnDirBadge.title = 'Turn Direction: Clockwise';
    }
    if (turnDirIcon) turnDirIcon.textContent = '↻';
    if (turnDirText) turnDirText.textContent = 'CW';

    const tableTurnRing = document.getElementById('tableTurnRing');
    if (tableTurnRing) tableTurnRing.className = 'table-turn-ring cw';

    const gameMessage = document.getElementById('gameMessage');
    if (gameMessage) gameMessage.textContent = 'Waiting to start...';

    const skipButton = document.getElementById('skipButton');
    if (skipButton) skipButton.style.display = 'none';

    const cpuActionBanner = document.getElementById('cpuActionBanner');
    if (cpuActionBanner) {
        cpuActionBanner.style.display = 'none';
        cpuActionBanner.textContent = '';
    }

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

    const lobbyModal = document.getElementById('lobbyModal');
    if (lobbyModal) lobbyModal.style.display = 'flex';
}

function updateTimeTravelUI(state) {
    const controls = document.getElementById('timeTravelControls');
    if (!controls) return;
    if (!state || state.status === 'no-game') {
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
        liveMoveBtn.style.display = 'block';
        moveIndicator.textContent = `Move ${historyIndex + 1}`;
        moveIndicator.classList.add('viewing-history');
    } else {
        liveMoveBtn.style.display = 'none';
        moveIndicator.textContent = 'Live';
        moveIndicator.classList.remove('viewing-history');
    }
}

function prevMove() {
    if (!window.currentGameState && !isViewingHistory) return;
    if (isViewingHistory && gameHistory.length > 0) {
        if (historyIndex > 0) {
            historyIndex--;
            renderGame(gameHistory[historyIndex]);
            updateTimeTravelUI(gameHistory[historyIndex]);
        }
        return;
    }

    fetch(`/api/history?t=${Date.now()}`, { cache: 'no-store' })
        .then(response => response.json())
        .then(history => {
            gameHistory = history;
            if (history.length === 0) return;
            isViewingHistory = true;
            cancelCpuTimer();
            historyIndex = history.length - 1;
            if (historyIndex > 0) {
                historyIndex--;
                renderGame(gameHistory[historyIndex]);
                updateTimeTravelUI(gameHistory[historyIndex]);
            }
        })
        .catch(err => {
            console.error("Error fetching history:", err);
        });
}

function nextMove() {
    if (!isViewingHistory || gameHistory.length === 0) return;
    if (historyIndex < gameHistory.length - 1) {
        historyIndex++;
        renderGame(gameHistory[historyIndex]);
        updateTimeTravelUI(gameHistory[historyIndex]);
    } else {
        goLive();
    }
}

function goLive() {
    isViewingHistory = false;
    fetchGameState();
}

function fetchGameState() {
    const gen = stateGeneration;
    return fetch(`/api/state?t=${Date.now()}`, { cache: 'no-store' })
        .then(response => response.json())
        .then(data => {
            if (gen !== stateGeneration) return;
            if (data.status === 'no-game') {
                resetGameUI();
                return;
            }

            window.currentGameState = data;
            document.getElementById('lobbyModal').style.display = 'none';
            if (!isDragging && !isViewingHistory) {
                renderGame(data);
                updateTimeTravelUI(data);
            } else if (isViewingHistory) {
                updateTimeTravelUI(data);
            }
            syncCpuScheduler(data);
        })
        .catch(err => {
            if (gen !== stateGeneration) return;
            console.error("Failed to fetch state:", err);
            document.getElementById('gameMessage').textContent = "Disconnected from server.";
        });
}

function startGame() {
    stateGeneration++;
    cancelCpuTimer({ invalidateInFlight: true });
    isViewingHistory = false;
    gameHistory = [];
    historyIndex = 0;
    lastMoveCount = -1;
    hasFiredConfetti = false;
    hasClosedGameOverModal = false;
    const playerName = document.getElementById('playerNameInput').value || 'Player 1';
    const cpuCount = document.getElementById('cpuCountInput').value || 2;
    fetch(`/api/start?playername=${encodeURIComponent(playerName)}&cpucount=${encodeURIComponent(cpuCount)}&${clientQueryParams()}`, { method: 'POST', cache: 'no-store' })
        .then(() => fetchGameState());
}

function playAgain(keepLevels = false) {
    document.getElementById('gameOverModal').style.display = 'none';
    stateGeneration++;
    cancelCpuTimer({ invalidateInFlight: true });
    isViewingHistory = false;
    gameHistory = [];
    historyIndex = 0;
    lastMoveCount = -1;
    hasFiredConfetti = false;
    hasClosedGameOverModal = false;
    const state = window.currentGameState;
    if (state && state.players) {
        const human = state.players.find(p => p.id === MY_PLAYER_ID);
        const cpus = state.players.filter(p => p.id !== MY_PLAYER_ID);
        const playerName = human ? human.name : (document.getElementById('playerNameInput').value || 'Player 1');
        const cpuCount = cpus.length || (document.getElementById('cpuCountInput').value || 2);
        const cpuLevels = keepLevels ? cpus.map(c => c.kLevel).filter(Boolean).join(',') : '';
        document.getElementById('playerNameInput').value = playerName;
        selectCpuCount(cpuCount);
        let url = `/api/start?playername=${encodeURIComponent(playerName)}&cpucount=${encodeURIComponent(cpuCount)}&${clientQueryParams()}`;
        if (keepLevels && cpuLevels) {
            url += `&cpulevels=${encodeURIComponent(cpuLevels)}`;
        }
        fetch(url, { method: 'POST', cache: 'no-store' })
            .then(() => fetchGameState());
    } else {
        startGame();
    }
}

function quitGame() {
    stateGeneration++;
    cancelCpuTimer({ invalidateInFlight: true });
    resetGameUI();
    fetch('/api/quit', { method: 'POST', cache: 'no-store' })
        .then(() => fetchGameState())
        .catch(() => {
            fetchGameState();
        });
}

let lastMoveCount = -1;

function renderGame(state) {
    if (state.moveCount !== lastMoveCount) {
        lastMoveCount = state.moveCount;
        if (state.gameMessage) {
            if (state.gameMessage.includes(" drew a card.")) {
                triggerDrawAnimation(state.gameMessage.split(" drew")[0]);
            } else if (state.gameMessage.includes(" played ")) {
                triggerPlayAnimation(state.gameMessage.split(" played ")[0]);
            } else if (state.gameMessage.includes(" discarded ")) {
                triggerDiscardAnimation(state.gameMessage.split(" discarded ")[0]);
            } else if (state.gameMessage.includes(" ruined ") || state.gameMessage.includes(" stole ") || state.gameMessage.includes(" took ") || state.gameMessage.includes(" used ") || state.gameMessage.includes(" returned a discard to hand") || state.gameMessage.includes(" returned discards to stack")) {
                let actionPlayer = state.players.find(p => state.gameMessage.startsWith(p.name));
                if (actionPlayer) {
                    triggerDiscardAnimation(actionPlayer.name);
                    triggerEffectAnimation(actionPlayer.name, state.gameMessage);
                }
            }
        }
    }
    document.getElementById('gameMessage').textContent = state.gameMessage || "Playing Ace's!";
    document.getElementById('drawPileCount').textContent = state.drawPileSize || 0;

    const bottomContainer = document.getElementById('bottomCardContainer');
    const bottomImg = document.getElementById('bottomCardImg');
    if (state.bottomCard && state.drawPileSize > 0) {
        bottomImg.src = getCardImagePath(state.bottomCard.suit, state.bottomCard.rank);
        bottomContainer.style.display = 'block';
    } else {
        bottomContainer.style.display = 'none';
    }

    if (state.gameOver) {
        if (!hasClosedGameOverModal) {
            document.getElementById('gameOverModal').style.display = 'flex';
        }
        document.getElementById('victoryWinnerName').textContent = state.gameMessage.replace(' Wins!', '');
        let winningAceSrc = '/images/cards/ace_of_spades.png';
        const winnerName = state.gameMessage.replace(' Wins!', '');
        const winner = state.players.find(p => p.name === winnerName);
        if (winner && winner.topStack) {
            winningAceSrc = getCardImagePath(winner.topStack.suit, winner.topStack.rank);
        }
        const aceCard = document.getElementById('victoryAceCard');
        if (aceCard) aceCard.src = winningAceSrc;

        if (!hasFiredConfetti) {
            hasFiredConfetti = true;
            createConfetti();
            setTimeout(createConfetti, 1500);
            setTimeout(createConfetti, 3000);
        }
    } else {
        hasFiredConfetti = false;
        hasClosedGameOverModal = false;
    }

    if (state.effectState && state.effectState.player === MY_PLAYER_ID && !state.gameOver && !isViewingHistory) {
        renderEffectModal(state);
        document.getElementById('effectModal').style.display = 'flex';
    } else {
        document.getElementById('effectModal').style.display = 'none';
    }

    const currentPlayer = state.players[state.currentPlayerIndex];
    document.getElementById('turnIndicator').textContent = currentPlayer ? currentPlayer.name : 'Unknown';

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

    const skipBtn = document.getElementById('skipButton');
    if (skipBtn) {
        if (currentPlayer && currentPlayer.id === MY_PLAYER_ID && !state.gameOver && !isViewingHistory) {
            skipBtn.style.display = 'block';
        } else {
            skipBtn.style.display = 'none';
        }
    }

    const opponentsContainer = document.getElementById('opponentsContainer');
    opponentsContainer.innerHTML = '';
    const humanHandContainer = document.getElementById('humanHandContainer');
    humanHandContainer.innerHTML = '';

    const totalPlayers = state.players.length;
    const pokerTable = document.getElementById('poker-table');
    if (pokerTable) {
        pokerTable.dataset.players = String(totalPlayers);
    }

    state.players.forEach((player, idx) => {
        const pos = getSeatPosition(idx, totalPlayers);
        const isActive = idx === state.currentPlayerIndex;

        const seatDiv = document.createElement('div');
        seatDiv.id = 'playerSeat-' + player.id;
        seatDiv.className = `seat ${isActive ? 'active-turn' : ''}`;
        seatDiv.style.left = `${pos.x}%`;
        seatDiv.style.top = `${pos.y}%`;

        const seatHeader = document.createElement('div');
        seatHeader.className = 'seat-header';

        const infoDiv = document.createElement('div');
        infoDiv.className = 'player-info';
        infoDiv.innerHTML = formatPlayerNameHtml(player) + (isActive ? '<span class="turn-dot" aria-hidden="true"></span>' : '');
        seatHeader.appendChild(infoDiv);

        const stackArea = document.createElement('div');
        stackArea.className = 'stack-area';

        // Stack display
        const stackDiv = document.createElement('div');
        stackDiv.className = 'card-slot stack stack-slot cascading-stack deck-3d';

        if (player.id === MY_PLAYER_ID) {
            stackDiv.ondragover = (e) => {
                if (isViewingHistory) return;
                e.preventDefault();
                e.dataTransfer.dropEffect = 'move';
                stackDiv.classList.add('drop-active-gold');
            };
            stackDiv.ondragleave = () => {
                stackDiv.classList.remove('drop-active-gold');
            };
            stackDiv.ondrop = (e) => {
                e.preventDefault();
                stackDiv.classList.remove('drop-active-gold');
                const cardIndex = e.dataTransfer.getData('text/plain');
                if (cardIndex) {
                    playCard(cardIndex);
                }
            };
        }

        if (player.stack && player.stack.length > 0) {
            const visualSize = Math.min(player.stack.length, 4);
            for (let i = visualSize - 1; i >= 0; i--) {
                const card = player.stack[i];
                const img = document.createElement('img');
                img.src = getCardImagePath(card.suit, card.rank);
                img.className = 'card-img stacked-card';
                img.style.setProperty('--stack-offset', (visualSize - 1) - i);
                stackDiv.appendChild(img);
            }
            if (player.stack.length > 1) {
                const depthBadge = document.createElement('span');
                depthBadge.className = 'stack-depth-badge';
                depthBadge.title = `${player.stack.length} cards in stack`;
                depthBadge.textContent = String(player.stack.length);
                stackDiv.appendChild(depthBadge);
            }
        } else {
            const label = document.createElement('div');
            label.className = 'slot-empty-label';
            label.textContent = 'STACK';
            stackDiv.appendChild(label);
        }
        stackArea.appendChild(stackDiv);

        // Discard Pile display
        const discardDiv = document.createElement('div');
        discardDiv.className = 'card-slot stack discard-slot deck-3d';

        if (player.id === MY_PLAYER_ID) {
            discardDiv.ondragover = (e) => {
                if (isViewingHistory) return;
                e.preventDefault();
                e.dataTransfer.dropEffect = 'move';
                discardDiv.classList.add('drop-active-orange');
            };
            discardDiv.ondragleave = () => {
                discardDiv.classList.remove('drop-active-orange');
            };
            discardDiv.ondrop = (e) => {
                e.preventDefault();
                discardDiv.classList.remove('drop-active-orange');
                const cardIndex = e.dataTransfer.getData('text/plain');
                if (cardIndex) {
                    discardCard(cardIndex);
                }
            };
        }
        if (player.discardPile && player.discardPile.length > 0) {
            const topDiscard = player.discardPile[0];
            const img = document.createElement('img');
            img.src = getCardImagePath(topDiscard.suit, topDiscard.rank);
            img.className = 'card-img';
            discardDiv.appendChild(img);
        } else {
            const label = document.createElement('div');
            label.className = 'slot-empty-label';
            label.textContent = 'DISCARD';
            discardDiv.appendChild(label);
        }
        stackArea.appendChild(discardDiv);

        seatDiv.appendChild(seatHeader);
        seatDiv.appendChild(stackArea);

        if (player.id !== MY_PLAYER_ID && player.handSize > 0) {
            const visualHandSize = player.handSize;
            const handDiv = document.createElement('div');
            handDiv.className = 'cpu-hand';
            handDiv.title = `${player.handSize} card${player.handSize === 1 ? '' : 's'} in hand`;
            handDiv.style.cssText = `--hand-size:${visualHandSize}`;
            for (let i = 0; i < visualHandSize; i++) {
                const back = document.createElement('div');
                back.className = 'cpu-card-back';
                back.style.cssText = `--fan-i:${i}; --fan-total:${visualHandSize}`;
                handDiv.appendChild(back);
            }
            seatDiv.appendChild(handDiv);
        }

        if (player.id === MY_PLAYER_ID) {
            // Render human hand wrapped in .card-container for crisp borders and gold-orange hover glow
            if (player.hand) {
                player.hand.forEach((card, cardIndex) => {
                    const cardDiv = document.createElement('div');
                    cardDiv.className = 'card-wrapper hand-card';
                    cardDiv.style.cssText = `--i:${cardIndex}; --total:${player.hand.length}`;

                    const innerContainer = document.createElement('div');
                    innerContainer.className = 'card-container';

                    const img = document.createElement('img');
                    img.src = getCardImagePath(card.suit, card.rank);
                    img.className = 'card-img';
                    img.draggable = false;

                    innerContainer.appendChild(img);
                    cardDiv.appendChild(innerContainer);

                    cardDiv.draggable = !isViewingHistory;
                    cardDiv.ondragstart = (e) => {
                        e.dataTransfer.setData('text/plain', cardIndex);
                        e.dataTransfer.effectAllowed = 'move';
                        isDragging = true;
                    };
                    cardDiv.ondragend = () => {
                        isDragging = false;
                        fetchGameState();
                    };

                    humanHandContainer.appendChild(cardDiv);
                });
            }
        }

        opponentsContainer.appendChild(seatDiv);
    });
}

function drawCard() {
    if (isViewingHistory) return;
    fetch(`/api/draw?player=${MY_PLAYER_ID}&${clientQueryParams()}`, { method: 'POST' })
        .then(() => fetchGameState());
}

function playCard(cardIndex) {
    if (isViewingHistory) return;

    const state = window.currentGameState;
    if (state) {
        const me = state.players.find(p => p.id === MY_PLAYER_ID);
        if (me && me.hand && me.hand[cardIndex]) {
            const card = me.hand[cardIndex];
            if (card.rank === 'JOKER') {
                showJokerModal(cardIndex);
                return;
            }
        }
    }

    fetch(`/api/play?player=${MY_PLAYER_ID}&cardidx=${cardIndex}&${clientQueryParams()}`, { method: 'POST' })
        .then(() => fetchGameState());
}

function playJoker(cardIndex, jokerVal) {
    document.getElementById('jokerModal').style.display = 'none';
    fetch(`/api/play?player=${MY_PLAYER_ID}&cardidx=${cardIndex}&jokerval=${jokerVal}&${clientQueryParams()}`, { method: 'POST' })
        .then(() => fetchGameState());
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
    const me = state.players.find(p => p.id === MY_PLAYER_ID);
    const topCard = me.stack && me.stack.length > 0 ? me.stack[0] : null;

    const allRanks = ['THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE', 'TEN', 'JACK', 'QUEEN'];
    let validRanks = allRanks;

    if (topCard) {
        let topRank = topCard.rank;
        if (topRank === 'JOKER' && me.jokerVal) {
            topRank = me.jokerVal;
        }
        const rankMap = {'ACE':0, 'TWO':1, 'THREE':2, 'FOUR':3, 'FIVE':4, 'SIX':5, 'SEVEN':6, 'EIGHT':7, 'NINE':8, 'TEN':9, 'JACK':10, 'QUEEN':11, 'KING':12};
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
    if (isViewingHistory) return;
    fetch(`/api/discard?player=${MY_PLAYER_ID}&cardidx=${cardIndex}&${clientQueryParams()}`, { method: 'POST' })
        .then(() => fetchGameState());
}

function skipTurn() {
    if (isViewingHistory) return;
    fetch(`/api/skip?player=${MY_PLAYER_ID}&${clientQueryParams()}`, { method: 'POST' })
        .then(() => fetchGameState());
}

function returnToHome() {
    document.getElementById('gameOverModal').style.display = 'none';
    quitGame();
}

function closeGameOverModal() {
    hasClosedGameOverModal = true;
    document.getElementById('gameOverModal').style.display = 'none';
}

// Speed configuration & event-driven single-flight CPU scheduler
const CLIENT_ID = (typeof crypto !== 'undefined' && crypto.randomUUID)
    ? crypto.randomUUID()
    : ('c-' + Date.now() + '-' + Math.random().toString(36).slice(2));

const DEFAULT_GAME_SPEED = 1.0;
const MIN_GAME_SPEED = 0.1;
const MAX_GAME_SPEED = 10.0;

function clampGameSpeed(val) {
    const num = parseFloat(val);
    if (!Number.isFinite(num)) return DEFAULT_GAME_SPEED;
    return Math.min(MAX_GAME_SPEED, Math.max(MIN_GAME_SPEED, num));
}

function getGameSpeedSeconds() {
    const raw = localStorage.getItem('gameSpeed');
    if (raw === null || raw.trim() === '') return DEFAULT_GAME_SPEED;
    return clampGameSpeed(raw);
}

function clientQueryParams() {
    return `client=${encodeURIComponent(CLIENT_ID)}&speed=${encodeURIComponent(getGameSpeedSeconds())}`;
}

function syncActiveClientWithServer() {
    return fetch('/api/sync-client?' + clientQueryParams(), { method: 'POST', cache: 'no-store' }).catch(() => {});
}

let cpuTimerId = null;
let cpuStepInFlight = false;
let cpuStepToken = 0;
let cpuWaitStartedAt = null;
let lastScheduledMoveCount = null;

function isCpuTurn(state) {
    if (!state || state.status === 'no-game' || state.gameOver) return false;
    if (!Array.isArray(state.players)) return false;
    const currentPlayer = state.players[state.currentPlayerIndex];
    if (!currentPlayer || currentPlayer.isPc) return false;
    if (state.effectState && state.effectState.player === MY_PLAYER_ID) return false;
    return true;
}

function cancelCpuTimer({ invalidateInFlight = false } = {}) {
    if (cpuTimerId !== null) {
        clearTimeout(cpuTimerId);
        cpuTimerId = null;
    }
    cpuWaitStartedAt = null;
    if (invalidateInFlight) {
        cpuStepToken++;
        cpuStepInFlight = false;
        lastScheduledMoveCount = null;
    }
}

function scheduleCpuStepAfter(delayMs) {
    if (cpuTimerId !== null) {
        clearTimeout(cpuTimerId);
        cpuTimerId = null;
    }
    const token = cpuStepToken;
    const gen = stateGeneration;
    cpuTimerId = setTimeout(() => {
        cpuTimerId = null;
        cpuWaitStartedAt = null;
        if (
            token !== cpuStepToken ||
            gen !== stateGeneration ||
            isViewingHistory ||
            !isCpuTurn(window.currentGameState) ||
            cpuStepInFlight
        ) {
            return;
        }
        const expectedMove = window.currentGameState.moveCount;
        let throttledDelayMs = null;
        let inactiveClient = false;
        cpuStepInFlight = true;
        fetch(`/api/cpu-turn?expectedmove=${encodeURIComponent(expectedMove)}&${clientQueryParams()}`, { method: 'POST', cache: 'no-store' })
            .then(r => r.json())
            .then(res => {
                if (token !== cpuStepToken || gen !== stateGeneration) return;
                if (res && res.status === 'throttled') {
                    throttledDelayMs = Math.max(30, Number(res.remainingMs) || 50);
                    return;
                }
                if (res && res.status === 'ignored' && res.reason === 'inactive-client') {
                    inactiveClient = true;
                    return;
                }
                return fetchGameState();
            })
            .catch(() => {
                if (token !== cpuStepToken || gen !== stateGeneration) return;
                return fetchGameState();
            })
            .finally(() => {
                if (token === cpuStepToken) {
                    cpuStepInFlight = false;
                }
                if (
                    token === cpuStepToken &&
                    gen === stateGeneration &&
                    !isViewingHistory &&
                    !inactiveClient &&
                    isCpuTurn(window.currentGameState)
                ) {
                    if (throttledDelayMs !== null) {
                        scheduleCpuStepAfter(throttledDelayMs);
                    } else {
                        syncCpuScheduler(window.currentGameState);
                    }
                }
            });
    }, Math.max(0, delayMs));
}

function syncCpuScheduler(state) {
    if (isViewingHistory || !isCpuTurn(state)) {
        cancelCpuTimer();
        lastScheduledMoveCount = null;
        return;
    }
    if (cpuStepInFlight) {
        return;
    }
    if (cpuTimerId !== null && lastScheduledMoveCount === state.moveCount) {
        return;
    }
    lastScheduledMoveCount = state.moveCount;
    cpuWaitStartedAt = performance.now();
    scheduleCpuStepAfter(getGameSpeedSeconds() * 1000);
}

function updateGameSpeed(val) {
    const clamped = clampGameSpeed(val);
    localStorage.setItem('gameSpeed', String(clamped));
    const slider = document.getElementById('gameSpeedSlider');
    if (slider) slider.value = String(clamped);
    const label = document.getElementById('gameSpeedValue');
    if (label) label.textContent = clamped.toFixed(1) + 's';

    if (!document.hidden) {
        syncActiveClientWithServer();
    }

    if (
        cpuTimerId !== null &&
        cpuWaitStartedAt !== null &&
        !cpuStepInFlight &&
        !isViewingHistory &&
        isCpuTurn(window.currentGameState)
    ) {
        const elapsedMs = performance.now() - cpuWaitStartedAt;
        const remainingMs = Math.max(0, clamped * 1000 - elapsedMs);
        scheduleCpuStepAfter(remainingMs);
    }
}

document.addEventListener('visibilitychange', () => {
    if (!document.hidden) {
        syncActiveClientWithServer().finally(() => fetchGameState());
    }
});

(function() {
    const raw = localStorage.getItem('gameSpeed');
    const speed = getGameSpeedSeconds();
    if (raw !== null && raw !== String(speed)) {
        localStorage.setItem('gameSpeed', String(speed));
    }
    const slider = document.getElementById('gameSpeedSlider');
    const label = document.getElementById('gameSpeedValue');
    if (slider) slider.value = String(speed);
    if (label) label.textContent = speed.toFixed(1) + 's';
})();

// Initial fetch
if (!document.hidden) {
    syncActiveClientWithServer().finally(() => fetchGameState());
} else {
    fetchGameState();
}

function getOpponents(state) {
    return state.players.filter(p => p.id !== MY_PLAYER_ID);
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
                <img src="${getCardImagePath(c.suit, c.rank)}" alt="${escapeHtml(c.rank)}" />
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
                <img src="${getCardImagePath(c.suit, c.rank)}" alt="${escapeHtml(c.rank)}" />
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
    document.getElementById('effectModal').style.display = 'none';
    queenSelectionState.moveCount = null;
    queenSelectionState.step = 'pick';
    queenSelectionState.keepIndices = [];
    queenSelectionState.putBackIndices = [];
    fetch(`/api/resolve-effect?${clientQueryParams()}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ player: MY_PLAYER_ID, ...payload })
    }).then(() => fetchGameState());
}

function topFourInOrder(stack) {
    if (!stack || stack.length < 4) return false;
    let nonJokers = [];
    const rankMap = {'ACE':0, 'TWO':1, 'THREE':2, 'FOUR':3, 'FIVE':4, 'SIX':5, 'SEVEN':6, 'EIGHT':7, 'NINE':8, 'TEN':9, 'JACK':10, 'QUEEN':11, 'KING':12};
    for (let i = 0; i < 4; i++) {
        if (stack[i].rank !== 'JOKER') {
            nonJokers.push({ i: i, ord: rankMap[stack[i].rank] });
        }
    }
    if (nonJokers.length < 2) return true;
    let isUp = true;
    let isDown = true;
    let firstNj = nonJokers[0];
    for (let k = 1; k < nonJokers.length; k++) {
        let nj = nonJokers[k];
        let diffIdx = nj.i - firstNj.i;
        let diffOrd = firstNj.ord - nj.ord;
        if (((diffOrd % 13) + 13) % 13 !== diffIdx % 13) isUp = false;
        if (((diffOrd % 13) + 13) % 13 !== ((-diffIdx % 13) + 13) % 13) isDown = false;
    }
    return isUp || isDown;
}

function renderEffectModal(state) {
    const effect = state.effectState;
    const content = document.getElementById('effectModalContent');
    const opps = getOpponents(state);

    let html = `<div class="effect-badge">Card Ability</div>`;
    html += `<h2 class="effect-title">${escapeHtml(effect.type)}</h2>`;

    if (effect.type === 'SEVEN') {
        window.sevenCardIdx = undefined;
        const myHand = state.players.find(p => p.id === MY_PLAYER_ID).hand || [];
        html += `<p class="effect-subtitle">Select a card from your hand (no Ace or Joker) to place on an opponent's stack.</p>`;
        html += `<div class="effect-cards-grid">`;
        myHand.forEach((c, idx) => {
            const blocked = c.rank === 'ACE' || c.rank === 'JOKER';
            if (blocked) {
                html += `<img src="${getCardImagePath(c.suit, c.rank)}" class="effect-card-choice seven-card disabled-card" title="Cannot give Ace or Joker" />`;
            } else {
                html += `<img src="${getCardImagePath(c.suit, c.rank)}" class="effect-card-choice seven-card" onclick="window.sevenCardIdx=${idx}; document.querySelectorAll('.seven-card').forEach(e=>e.classList.remove('selected')); this.classList.add('selected');" />`;
            }
        });
        html += `</div>`;
        html += `<p class="field-label" style="text-align:center;">Choose Target Opponent</p>`;
        html += `<div class="effect-cards-grid" style="margin-top:0.5rem;">`;
        opps.forEach(opp => {
            html += `<button type="button" onclick="if(window.sevenCardIdx!==undefined) resolveEffect({targetId: '${opp.id}', cardIdx: window.sevenCardIdx})" class="btn-accent">${escapeHtml(opp.name)}</button>`;
        });
        html += `</div>`;
    }
    else if (effect.type === 'EIGHT') {
        html += `<p class="effect-subtitle">Steal a random card from an opponent's hand, top stack, or top discard.</p>`;
        html += `<div class="effect-target-list">`;
        opps.forEach(opp => {
            const handDisabled = !opp.handSize || opp.handSize <= 0 ? 'disabled' : '';
            const stackDisabled = opp.stackSize <= 1 ? 'disabled' : '';
            const discardDisabled = !opp.discardPile || opp.discardPile.length === 0 ? 'disabled' : '';
            html += `<div class="effect-target-row">
                <span class="effect-target-name">${escapeHtml(opp.name)}</span>
                <div class="effect-target-actions">
                    <button type="button" class="btn-cool" ${handDisabled} onclick="resolveEffect({targetId: '${opp.id}', choice: 'HAND'})">Hand</button>
                    <button type="button" class="btn-accent" ${stackDisabled} onclick="resolveEffect({targetId: '${opp.id}', choice: 'STACK'})">Stack</button>
                    <button type="button" class="btn-cool" ${discardDisabled} onclick="resolveEffect({targetId: '${opp.id}', choice: 'DISCARD'})">Discard</button>
                </div>
            </div>`;
        });
        html += `</div>`;
    }
    else if (effect.type === 'TEN') {
        html += `<p class="effect-subtitle">Take the top 3 cards from an opponent's stack (requires at least 4 cards in order).</p>`;
        html += `<div class="effect-target-list">`;
        opps.forEach(opp => {
            const stackDisabled = !topFourInOrder(opp.stack) ? 'disabled' : '';
            html += `<div class="effect-target-row">
                <span class="effect-target-name">${escapeHtml(opp.name)}</span>
                <div class="effect-target-actions">
                    <button type="button" class="btn-accent" ${stackDisabled} onclick="resolveEffect({targetId: '${opp.id}', choice: 'STACK'})">Take 3 from Stack</button>
                </div>
            </div>`;
        });
        html += `</div>`;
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
        html += `<p class="effect-subtitle">Select <strong>1 card</strong> to return to your hand, or <strong>2 cards</strong> to move to your stack.</p>`;
        const myDiscard = state.players.find(p => p.id === MY_PLAYER_ID).discardPile || [];
        html += `<div class="effect-cards-grid">`;
        myDiscard.forEach((c, idx) => {
            html += `<img src="${getCardImagePath(c.suit, c.rank)}" class="effect-card-choice joker-card" data-idx="${idx}" onclick="this.classList.toggle('selected');" />`;
        });
        html += `</div>`;
        html += `<button type="button" class="btn-accent" onclick="
            const selected = Array.from(document.querySelectorAll('.joker-card.selected')).map(el=>parseInt(el.dataset.idx));
            if(selected.length === 1) resolveEffect({choice: 'HAND', cardIdx1: selected[0]});
            else if(selected.length > 0) resolveEffect({choice: 'STACK', cardIdx1: selected[0], cardIdx2: selected[1]});
        ">Confirm Selection</button>`;
    }

    content.innerHTML = html;
}

function createConfetti() {
    var container = document.getElementById('confettiContainer');
    if (!container) return;
    var colors = ['#ffd166', '#fbbf24', '#f59e0b', '#f97316', '#ea580c', '#38bdf8', '#7dd3fc', '#f0f9ff'];
    for (var i = 0; i < 100; i++) {
        var confetti = document.createElement('div');
        confetti.className = 'confetti';
        confetti.style.left = Math.random() * 100 + '%';
        confetti.style.backgroundColor = colors[Math.floor(Math.random() * colors.length)];
        confetti.style.width = (Math.random() * 10 + 5) + 'px';
        confetti.style.height = (Math.random() * 15 + 10) + 'px';
        confetti.style.animationDuration = (Math.random() * 2 + 2) + 's';
        confetti.style.animationDelay = (Math.random() * 0.5) + 's';
        container.appendChild(confetti);

        setTimeout((function(c) {
            return function() { c.remove(); };
        })(confetti), 3000);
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

    const player = state.players.find(p => p.name === playerName);
    if (!player) return;

    let targetX, targetY;

    if (player.id === MY_PLAYER_ID) {
        const humanArea = document.getElementById('humanHandContainer');
        const rect = humanArea.getBoundingClientRect();
        targetX = rect.left + rect.width / 2;
        targetY = rect.top + rect.height / 2;
    } else {
        const seat = document.getElementById('playerSeat-' + player.id);
        if (seat) {
            const seatRect = seat.getBoundingClientRect();
            targetX = seatRect.left + seatRect.width / 2;
            targetY = seatRect.top + seatRect.height / 2;
        } else {
            return;
        }
    }

    const card = document.createElement('div');
    card.className = 'flying-card-ghost';
    card.style.transition = `all ${animDurationSec}s ease-out`;
    card.innerHTML = `<img src="${CARD_BACK_SRC}" alt="" />`;

    card.style.left = deckRect.left + 'px';
    card.style.top = deckRect.top + 'px';
    document.body.appendChild(card);

    setTimeout(() => {
        card.style.left = (targetX - 30) + 'px';
        card.style.top = (targetY - 42) + 'px';
        card.style.opacity = '0';
        card.style.transform = 'scale(0.5)';
    }, 50);

    setTimeout(() => {
        card.remove();
    }, 50 + animDurationMs + 50);
}

function triggerPlayAnimation(playerName) {
    const state = window.currentGameState;
    if (!state) return;

    const speed = getGameSpeedSeconds();
    const animDurationMs = Math.max(80, Math.min(800, speed * 1000 * 0.5));

    const player = state.players.find(p => p.name === playerName);
    if (!player) return;

    let startX, startY;
    if (player.id === MY_PLAYER_ID) {
        const rect = document.getElementById('humanHandContainer').getBoundingClientRect();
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
    card.style.transition = `all ${animDurationMs / 1000}s ease-out`;
    card.innerHTML = `<img src="${CARD_BACK_SRC}" alt="" />`;

    card.style.left = (startX - 30) + 'px';
    card.style.top = (startY - 42) + 'px';
    document.body.appendChild(card);

    setTimeout(() => {
        card.style.left = (window.innerWidth / 2 - 30) + 'px';
        card.style.top = '250px';
        card.style.opacity = '0';
        card.style.transform = 'scale(1.2) rotate(10deg)';
    }, 50);
    setTimeout(() => card.remove(), 50 + animDurationMs + 50);
}

function triggerDiscardAnimation(playerName) {
    const state = window.currentGameState;
    if (!state) return;

    const speed = getGameSpeedSeconds();
    const animDurationMs = Math.max(80, Math.min(800, speed * 1000 * 0.5));

    const player = state.players.find(p => p.name === playerName);
    if (!player) return;

    let startX, startY;

    if (player.id === MY_PLAYER_ID) {
        const rect = document.getElementById('humanHandContainer').getBoundingClientRect();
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
    card.style.transition = `all ${animDurationMs / 1000}s ease-out`;
    card.innerHTML = `<img src="${CARD_BACK_SRC}" alt="" />`;

    card.style.left = (startX - 30) + 'px';
    card.style.top = (startY - 42) + 'px';
    document.body.appendChild(card);

    setTimeout(() => {
        card.style.left = (startX - 50) + 'px';
        card.style.top = (startY + 50) + 'px';
        card.style.opacity = '0';
        card.style.transform = 'scale(1.1) rotate(-15deg)';
    }, 50);
    setTimeout(() => card.remove(), 50 + animDurationMs + 50);
}

function triggerEffectAnimation(playerName, messageText) {
    const effectDiv = document.createElement('div');
    effectDiv.className = 'effect-toast';
    effectDiv.innerHTML = `<span class="effect-toast-icon" aria-hidden="true">✦</span><div>${escapeHtml(messageText)}</div>`;
    document.body.appendChild(effectDiv);

    setTimeout(() => {
        effectDiv.style.opacity = '1';
        effectDiv.style.transform = 'translate(-50%, -50%) scale(1)';
    }, 50);

    const speed = getGameSpeedSeconds();
    const holdMs = Math.max(250, Math.min(3000, speed * 1000));

    setTimeout(() => {
        effectDiv.style.opacity = '0';
        effectDiv.style.transform = 'translate(-50%, -50%) scale(1.12)';
    }, 50 + holdMs);
    setTimeout(() => effectDiv.remove(), 50 + holdMs + 300);
}
