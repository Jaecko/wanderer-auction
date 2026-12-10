# Wanderer Auction 1.3.16

### Fixed
- Gear tab: past six other pieces for a slot, a "+N others" line shows the rest instead of cutting them silently (mouse and controller).

# Wanderer Auction 1.3.15

### Fixed
- Gear: the button said it opens the piece in the game's window, which is not what it does. It gives the piece as a link in the chat and shows the game's own window untouched; Shift+click on that link makes the game look the piece up in its window, where you buy it.
- Buying and bidding (Buy and Good deals tabs, your bids): each call to the game is made right in your click. When the game refuses a purchase made from Wanderer, you are told once, the refusal is kept for the account, and the buy buttons become "Buy in the game's window": the item as a link in the chat and the game's window to buy it yourself. Nothing fails silently.
- New command /wauction buy: tells whether purchases are made from Wanderer or in the game's window; /wauction buy retry tries from Wanderer again.

### New
- The shopping list has a new section, Usual rebuys: what Wanderer learned you buy again and again at merchants (it needs the Wanderer update that comes with it), with the usual count and what you carry. Click one to forget it or add it to your shopping list (always on you, bought on arrival if you chose that). Nothing more is bought by itself; without learned provisions the section does not appear.
