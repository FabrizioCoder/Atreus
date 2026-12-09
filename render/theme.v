module render

// Design tokens of the cards (#15). The same values are in the Figma file.
pub const ink = '#0B0C17' // card background
pub const surface = '#131428' // panels, rows
pub const surface2 = '#1B1C36' // empty slots, bar tracks
pub const line_color = '#2A2C4F' // panel strokes, dividers
pub const text_color = '#ECEBFF' // primary text
pub const muted = '#8C8DB0' // secondary text
pub const dim = '#5D5F86' // inactive tabs, footer
pub const violet = '#7C5CFF' // brand, "you", active tab
pub const coral = '#FF6B4A' // going up only: LP gain, MVP, promotion
pub const win = '#46E3A0' // match result only
pub const loss = '#FF4D6D'
pub const blue_team = '#5B8CFF'
pub const red_team = '#FF5A6E'

pub const width = 1200 // every card
pub const margin = 48
pub const radius = 24

// Smallest sizes that stay legible when Discord shows the card about 550 px wide.
pub const min_mono = 16
pub const min_text = 18

// Heights per command: every page of a command shares one, so the message does not jump.
pub const height_default = 675 // /profile, /match, /compare, alerts, rank-up
pub const height_live = 780
pub const height_build = 800
pub const height_history = 900
pub const height_leaderboard = 920
pub const height_state = 360

pub const sans = 'Space Grotesk'
pub const mono = 'JetBrains Mono'
pub const tracking = 0.1 // mono labels: uppercase, +10%
