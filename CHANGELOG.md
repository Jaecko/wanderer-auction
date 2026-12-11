# Wanderer Auction 1.3.19

### New
- Sales book: what you post is followed to the mailbox (sold, expired or canceled). When an item keeps coming back, the sale card says how much in deposits it cost, how many more returns it can take, and when a merchant pays better. The same is said over the item, and /wauction sales sums it up.

# Wanderer Auction 1.3.17

### Fixed
- Selling and canceling: the game can refuse more than purchases to an addon (posting a sale, confirming one it warned about, canceling an auction). Such a refusal used to leave the Auction window stuck until /reload. Now it is heard, kept for the account (per kind), and the button lets go at once: the item is given as a link in the chat, the game's own window is shown, and you finish there ("Post in the game", "In game" on the cancel button). /wauction buy tells what is kept, /wauction buy retry tries from Wanderer again.
- A foreign game error right after posting no longer counts against the sale, and no longer turns on whole-silver prices; only the game's own auction price errors do.
- Buying, bidding and canceling never wait forever: a purchase the game never answers is let go after 15 seconds, and the game's auction house error lets go of any purchase, bid or cancel waiting. An auction house that never says it is ready is taken as ready after 15 seconds of silence.
- Debug sessions also note ADDON_ACTION_BLOCKED, ADDON_ACTION_FORBIDDEN and AUCTION_CANCELED.
