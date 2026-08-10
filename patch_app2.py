import re

with open("public/js/app2.js", "r") as f:
    text = f.read()

render_game_start_pattern = re.compile(r"(function renderGame\(state\) \{\n.*?)(?=\n    const currentPlayer)", re.DOTALL)
def render_game_patch(m):
    return m.group(1) + """
    if (state.effectState && state.effectState.player === MY_PLAYER_ID && !state.gameOver) {
        renderEffectModal(state);
        document.getElementById('effectModal').style.display = 'flex';
    } else {
        document.getElementById('effectModal').style.display = 'none';
    }
"""

text = render_game_start_pattern.sub(render_game_patch, text)

# Add renderEffectModal function at the end
new_functions = """
function getOpponents(state) {
    return state.players.filter(p => p.id !== MY_PLAYER_ID);
}

function resolveEffect(payload) {
    document.getElementById('effectModal').style.display = 'none';
    fetch('/api/resolve-effect', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ player: MY_PLAYER_ID, ...payload })
    }).then(() => fetchGameState());
}

function renderEffectModal(state) {
    const effect = state.effectState;
    const content = document.getElementById('effectModalContent');
    const opps = getOpponents(state);
    
    let html = `<h2 style="color:var(--accent); margin-top:0;">Resolve Effect: ${effect.type}</h2>`;
    
    if (effect.type === 'SEVEN') {
        const myHand = state.players.find(p => p.id === MY_PLAYER_ID).hand || [];
        html += `<p>Select a card from your hand to ruin an opponent's stack.</p>`;
        html += `<div style="display:flex; flex-wrap:wrap; gap:10px; justify-content:center; margin:1rem 0;">`;
        myHand.forEach((c, idx) => {
            html += `<img src="${getCardImagePath(c.suit, c.rank)}" style="width:60px; cursor:pointer;" onclick="window.sevenCardIdx=${idx}; document.querySelectorAll('.seven-card').forEach(e=>e.style.border='none'); this.style.border='2px solid yellow';" class="seven-card" />`;
        });
        html += `</div>`;
        html += `<p>Select Opponent:</p><div style="display:flex; gap:10px; justify-content:center;">`;
        opps.forEach(opp => {
            html += `<button onclick="if(window.sevenCardIdx!==undefined) resolveEffect({targetId: '${opp.id}', cardIdx: window.sevenCardIdx})" class="danger-btn">${opp.name}</button>`;
        });
        html += `</div>`;
    } 
    else if (effect.type === 'EIGHT') {
        html += `<p>Steal a random card from an opponent's hand, top stack, or top discard.</p>`;
        html += `<p>Select Target & Choice:</p><div style="display:flex; flex-direction:column; gap:10px; align-items:center;">`;
        opps.forEach(opp => {
            html += `<div style="display:flex; gap:5px; align-items:center;">
                <span style="width:100px;">${opp.name}:</span>
                <button onclick="resolveEffect({targetId: '${opp.id}', choice: 'HAND'})">Hand</button>
                <button onclick="resolveEffect({targetId: '${opp.id}', choice: 'STACK'})">Stack</button>
                <button onclick="resolveEffect({targetId: '${opp.id}', choice: 'DISCARD'})">Discard</button>
            </div>`;
        });
        html += `</div>`;
    }
    else if (effect.type === 'TEN') {
        html += `<p>Take up to 3 cards from an opponent's stack or 1 from discard.</p>`;
        html += `<div style="display:flex; flex-direction:column; gap:10px; align-items:center;">`;
        opps.forEach(opp => {
            html += `<div style="display:flex; gap:5px; align-items:center;">
                <span style="width:100px;">${opp.name}:</span>
                <button onclick="resolveEffect({targetId: '${opp.id}', choice: 'STACK'})">Stack</button>
                <button onclick="resolveEffect({targetId: '${opp.id}', choice: 'DISCARD'})">Discard</button>
            </div>`;
        });
        html += `</div>`;
    }
    else if (effect.type === 'QUEEN') {
        html += `<p>Fortune Seer! Pick one card to KEEP in your hand. The remaining two will be placed back on the deck (left card on top).</p>`;
        html += `<div style="display:flex; gap:15px; justify-content:center; margin:1rem 0;" id="queenCardsContainer">`;
        effect.cards.forEach((c, idx) => {
            html += `<div style="text-align:center;">
                <img src="${getCardImagePath(c.suit, c.rank)}" style="width:80px;" />
                <br/><button onclick="resolveEffect({keepIdx: ${idx}, order: 0})" style="margin-top:5px;">Keep This</button>
            </div>`;
        });
        html += `</div>`;
    }
    else if (effect.type === 'JOKER') {
        html += `<p>Move 2 cards from discard to stack OR 1 from discard to hand.</p>`;
        const myDiscard = state.players.find(p => p.id === MY_PLAYER_ID).discardPile || [];
        html += `<div style="display:flex; flex-wrap:wrap; gap:10px; justify-content:center; margin:1rem 0;">`;
        myDiscard.forEach((c, idx) => {
            html += `<img src="${getCardImagePath(c.suit, c.rank)}" style="width:60px; cursor:pointer;" onclick="this.classList.toggle('selected');" class="joker-card" data-idx="${idx}" />`;
        });
        html += `</div>`;
        html += `<button onclick="
            const selected = Array.from(document.querySelectorAll('.joker-card.selected')).map(el=>parseInt(el.dataset.idx));
            if(selected.length === 1) resolveEffect({choice: 'HAND', cardIdx1: selected[0]});
            else if(selected.length > 0) resolveEffect({choice: 'STACK', cardIdx1: selected[0], cardIdx2: selected[1]});
        ">Submit</button>`;
    }

    content.innerHTML = html;
}
"""

with open("public/js/app2.js", "w") as f:
    f.write(text + new_functions)
