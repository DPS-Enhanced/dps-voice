// Every line at the same loudness, from where it is said, with the street around it.
var Voice = (function () {
  var TARGET = -25;   // dBFS: how loud speech is before distance
  var MOST = 14;      // dB, so a noisy recording is not blown up

  // How loud the speaking parts are, without the pauses.
  function loudness(buffer) {
    var x = buffer.getChannelData(0), n = Math.floor(buffer.sampleRate * 0.05), parts = [], peak = 0;
    for (var i = 0; i + n <= x.length; i += n) {
      var sum = 0;
      for (var j = i; j < i + n; j++) { sum += x[j] * x[j]; var a = Math.abs(x[j]); if (a > peak) peak = a; }
      parts.push(sum / n);
    }
    if (!parts.length || !peak) return null;
    var loud = Math.max.apply(null, parts) / 100;   // 20 dB under the loudest part is a pause
    var said = parts.filter(function (p) { return p >= loud; });
    return { db: 10 * Math.log10(said.reduce(function (s, p) { return s + p; }, 0) / said.length), peak: peak };
  }

  // What to turn a line up or down by. A shout keeps a little of being a shout.
  function levelFor(buffer) {
    var l = loudness(buffer);
    if (!l) return 1;
    var db = Math.min(MOST, (TARGET - l.db) * 0.85);
    return Math.min(Math.pow(10, db / 20), 0.8 / l.peak);
  }

  // A short echo, made once: small room or street.
  var echoes = new WeakMap();
  function echo(ctx) {
    if (echoes.has(ctx)) return echoes.get(ctx);
    var n = Math.floor(ctx.sampleRate * 0.5), b = ctx.createBuffer(2, n, ctx.sampleRate);
    for (var c = 0; c < 2; c++) {
      var x = b.getChannelData(c);
      for (var i = 0; i < n; i++) x[i] = (Math.random() * 2 - 1) * Math.pow(1 - i / n, 4);
    }
    echoes.set(ctx, b);
    return b;
  }

  // place = { volume, side (-1 left, 1 right), tone (Hz: what gets through), room (0 to 1) }
  function chain(ctx, buffer, place) {
    var src = ctx.createBufferSource(), level = ctx.createGain(), tone = ctx.createBiquadFilter(),
      side = ctx.createStereoPanner(), volume = ctx.createGain(), room = ctx.createConvolver(), wet = ctx.createGain();
    src.buffer = buffer;
    level.gain.value = levelFor(buffer);
    tone.type = 'lowpass';
    tone.Q.value = 0.5;
    room.buffer = echo(ctx);
    src.connect(level); level.connect(tone); tone.connect(side); side.connect(volume); volume.connect(ctx.destination);
    side.connect(room); room.connect(wet); wet.connect(volume);

    function move(p, now) {
      var t = ctx.currentTime, glide = now ? 0.001 : 0.08;
      volume.gain.setTargetAtTime(p.volume, t, glide);
      tone.frequency.setTargetAtTime(p.tone || 16000, t, glide);
      side.pan.setTargetAtTime(p.side || 0, t, glide);
      wet.gain.setTargetAtTime(p.room || 0, t, glide);
    }
    volume.gain.value = place.volume;
    tone.frequency.value = place.tone || 16000;
    side.pan.value = place.side || 0;
    wet.gain.value = place.room || 0;
    return { src: src, move: move };
  }

  return { loudness: loudness, chain: chain };
})();
