--- Where a line comes from and how much of it gets through: volume, side, tone, room.
--- d = how far, side = -1 left to 1 right, wall = something solid in between, inside = the listener is in a room.
function SoundPlace(d, side, wall, inside, range, volume)
    local s = Config.sound
    if d > range then return { volume = 0.0, side = 0.0, tone = 1000, room = 0.0 } end
    -- full up to talking distance, then down to nothing at the edge
    local far = math.max(0.0, (d - s.near) / math.max(0.1, range - s.near))
    return {
        volume = volume * s.level * (1.0 - far) ^ 1.6 * (wall and s.wallVolume or 1.0),
        side   = side * math.min(1.0, d / 3.0) * 0.7,
        tone   = wall and s.wallTone or math.floor(16000 - 11000 * far),
        room   = (inside and s.roomInside or s.roomStreet) * (0.5 + far),
    }
end
