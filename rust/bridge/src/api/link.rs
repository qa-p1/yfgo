//! Sealed messages between people who know the same secret.
use flutter_rust_bridge::frb;
use yfgo_core::link::{bytes64, text64, Room};

/// What somebody in a room said.
pub struct YfHeard {
    /// A number that stays the same for one person in one room.
    pub author: String,
    /// Unix seconds.
    pub at: i64,
    pub text: String,
}

#[frb(opaque)]
pub struct YfRoom(Room);

impl YfRoom {
    /// `secret` as it stands in the link. Null when it is none.
    #[frb(sync)]
    pub fn open(secret: String) -> Option<YfRoom> {
        Room::new(&bytes64(&secret)?).map(YfRoom)
    }

    /// The name of the room on a relay. It says nothing about the secret.
    #[frb(sync)]
    pub fn tag(&self) -> String {
        self.0.tag().to_owned()
    }

    /// Seals and signs a text as an event for a relay. `dice`: 44 random bytes, new ones each time.
    #[frb(sync)]
    pub fn write(&self, writer: String, dice: Vec<u8>, at: i64, until: i64, text: String) -> Option<String> {
        self.0.write(&bytes64(&writer)?, &dice, at, until, &text)
    }

    /// Null for all that is not from somebody with the secret.
    #[frb(sync)]
    pub fn read(&self, event: String) -> Option<YfHeard> {
        self.0.read(&event).map(|h| YfHeard {
            author: h.author,
            at: h.at,
            text: h.text,
        })
    }
}

/// Random bytes as letters for a link.
#[frb(sync)]
pub fn yf_secret(dice: Vec<u8>) -> String {
    text64(&dice)
}
