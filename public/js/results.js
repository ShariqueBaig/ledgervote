/* Results + "time travel" replay. Data comes from two JSON endpoints backed by
   stored procedures: usp_ResultsAt (names, optional @At) and usp_Timeline (every
   ballot's timestamp + candidate, nothing about the voter). */
(function () {
  'use strict';
  var root = document.getElementById('results');
  if (!root) return;
  var electionId = root.getAttribute('data-election');
  var live = root.getAttribute('data-live') === '1';
  var COLORS = ['#0a7a57', '#1f4fd1', '#c2410c', '#7c3aed', '#0e7490', '#a16207'];

  var $ = function (id) { return document.getElementById(id); };
  var slider = $('slider'), playBtn = $('play'), clock = $('clock'), chart = $('chart');
  var fmtTime = new Intl.DateTimeFormat('en-GB', { timeZone: 'Asia/Karachi', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: false });

  var candidates = [];   // [{id, name, color}]
  var ballots = [];      // [[ms, candidateId]] sorted
  var eligible = 0;
  var t0 = 0, t1 = 0, playing = null, atEnd = true;

  function getJSON(url) {
    return fetch(url, { headers: { Accept: 'application/json' } }).then(function (r) {
      if (!r.ok) throw new Error('HTTP ' + r.status);
      return r.json();
    });
  }

  function countAt(T) {
    // binary search: number of ballots with time <= T
    var lo = 0, hi = ballots.length;
    while (lo < hi) { var mid = (lo + hi) >> 1; if (ballots[mid][0] <= T) lo = mid + 1; else hi = mid; }
    var counts = {};
    candidates.forEach(function (c) { counts[c.id] = 0; });
    for (var i = 0; i < lo; i++) counts[ballots[i][1]] = (counts[ballots[i][1]] || 0) + 1;
    return { n: lo, counts: counts };
  }

  function el(tag, attrs, text) {
    var e = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (k) { e.setAttribute(k, attrs[k]); });
    if (text != null) e.textContent = text;
    return e;
  }

  function buildBars() {
    var bars = $('bars');
    bars.textContent = '';
    candidates.forEach(function (c) {
      var row = el('div', { class: 'bar-row', id: 'row-' + c.id });
      var label = el('div', { class: 'label' });
      var name = el('strong', {}, c.name);
      label.appendChild(name);
      label.appendChild(el('span', { class: 'n', id: 'n-' + c.id }, '0'));
      var track = el('div', { class: 'track' });
      var fill = el('div', { class: 'fill', id: 'f-' + c.id });
      fill.style.background = c.color;
      track.appendChild(fill);
      row.appendChild(label);
      row.appendChild(track);
      bars.appendChild(row);
    });
    var legend = $('legend');
    legend.textContent = '';
    candidates.forEach(function (c) {
      var s = el('span');
      var i = el('i'); i.style.background = c.color;
      s.appendChild(i); s.appendChild(document.createTextNode(c.name));
      legend.appendChild(s);
    });
  }

  function render(T) {
    var r = countAt(T);
    var order = candidates.slice().sort(function (a, b) { return r.counts[b.id] - r.counts[a.id]; });
    var bars = $('bars');
    order.forEach(function (c, idx) {
      var v = r.counts[c.id];
      var share = r.n ? (100 * v) / r.n : 0;
      $('n-' + c.id).textContent = v + ' · ' + share.toFixed(1) + '%';
      $('f-' + c.id).style.width = share + '%';
      var row = $('row-' + c.id);
      bars.appendChild(row); // re-order by votes
      var badge = row.querySelector('.lead-badge');
      if (idx === 0 && v > 0 && (!order[1] || v > r.counts[order[1].id])) {
        if (!badge) { badge = el('span', { class: 'lead-badge' }, 'LEADING'); row.querySelector('strong').appendChild(badge); }
      } else if (badge) badge.remove();
    });
    var lead = order[0], second = order[1];
    $('s-counted').textContent = r.n.toLocaleString();
    $('s-turnout').textContent = eligible ? ((100 * r.n) / eligible).toFixed(1) + '%' : '—';
    $('s-leader').textContent = r.n && lead ? lead.name.split(' ')[0] : '—';
    $('s-leader-label').textContent = live && T >= t1 ? 'leading' : (T >= t1 ? 'winner' : 'leading at this moment');
    $('s-margin').textContent = r.n && second ? '+' + (r.counts[lead.id] - r.counts[second.id]) : '—';
    clock.textContent = fmtTime.format(new Date(T)) + ' PKT';
    drawCursor(T);
  }

  function drawChart() {
    while (chart.firstChild) chart.removeChild(chart.firstChild);
    var NS = 'http://www.w3.org/2000/svg';
    var W = 400, H = 190, pad = 6, steps = 120;
    var final = countAt(t1);
    var maxV = 1;
    candidates.forEach(function (c) { maxV = Math.max(maxV, final.counts[c.id]); });
    for (var g = 1; g <= 3; g++) {
      var gl = document.createElementNS(NS, 'line');
      var gy = H - pad - ((H - 2 * pad) * g) / 4;
      gl.setAttribute('x1', 0); gl.setAttribute('x2', W); gl.setAttribute('y1', gy); gl.setAttribute('y2', gy);
      gl.setAttribute('stroke', '#e2ddd2'); gl.setAttribute('stroke-width', '1');
      chart.appendChild(gl);
    }
    candidates.forEach(function (c) {
      var pts = [];
      for (var s = 0; s <= steps; s++) {
        var T = t0 + ((t1 - t0) * s) / steps;
        var v = countAt(T).counts[c.id];
        pts.push(((W * s) / steps).toFixed(1) + ',' + (H - pad - ((H - 2 * pad) * v) / maxV).toFixed(1));
      }
      var pl = document.createElementNS(NS, 'polyline');
      pl.setAttribute('points', pts.join(' '));
      pl.setAttribute('fill', 'none');
      pl.setAttribute('stroke', c.color);
      pl.setAttribute('stroke-width', '2.2');
      pl.setAttribute('vector-effect', 'non-scaling-stroke');
      pl.setAttribute('stroke-linejoin', 'round');
      chart.appendChild(pl);
    });
    var cur = document.createElementNS(NS, 'line');
    cur.setAttribute('id', 'cursor');
    cur.setAttribute('y1', 0); cur.setAttribute('y2', H);
    cur.setAttribute('stroke', '#17191e'); cur.setAttribute('stroke-width', '1.2');
    cur.setAttribute('stroke-dasharray', '3 3'); cur.setAttribute('vector-effect', 'non-scaling-stroke');
    chart.appendChild(cur);
  }

  function drawCursor(T) {
    var cur = document.getElementById('cursor');
    if (!cur || t1 === t0) return;
    var x = (400 * (T - t0)) / (t1 - t0);
    cur.setAttribute('x1', x); cur.setAttribute('x2', x);
  }

  var sliderToTime = function (v) { return t0 + ((t1 - t0) * v) / 1000; };

  slider.addEventListener('input', function () {
    stop();
    atEnd = Number(slider.value) >= 1000;
    render(sliderToTime(Number(slider.value)));
    $('dbcheck').textContent = '';
  });

  function stop() { if (playing) { cancelAnimationFrame(playing); playing = null; playBtn.textContent = '▶ Play'; } }

  playBtn.addEventListener('click', function () {
    if (playing) return stop();
    var start = Number(slider.value) >= 1000 ? 0 : Number(slider.value);
    var began = performance.now(), dur = 12000 * (1 - start / 1000);
    playBtn.textContent = '❚❚ Pause';
    function frame(now) {
      var v = Math.min(1000, start + ((now - began) / dur) * (1000 - start));
      slider.value = v;
      render(sliderToTime(v));
      if (v < 1000) playing = requestAnimationFrame(frame); else { stop(); atEnd = true; }
    }
    playing = requestAnimationFrame(frame);
  });

  $('ask').addEventListener('click', function () {
    var T = new Date(sliderToTime(Number(slider.value)));
    $('dbcheck').textContent = 'Asking Azure SQL…';
    getJSON('/api/e/' + electionId + '/results?at=' + encodeURIComponent(T.toISOString())).then(function (d) {
      var total = d.results.reduce(function (a, r) { return a + r.Votes; }, 0);
      $('dbcheck').textContent = 'usp_ResultsAt @At = ' + T.toISOString() + ' → ' +
        d.results.map(function (r) { return r.FullName.split(' ')[0] + ' ' + r.Votes; }).join(', ') +
        ' (' + total + ' ballots, ' + d.ms + ' ms in the database)';
    }).catch(function (e) { $('dbcheck').textContent = 'Error: ' + e.message; });
  });

  function load(first) {
    return Promise.all([
      getJSON('/api/e/' + electionId + '/results'),
      getJSON('/api/e/' + electionId + '/timeline'),
    ]).then(function (res) {
      var r = res[0], tl = res[1];
      eligible = r.eligible;
      if (first) {
        candidates = r.results.slice().sort(function (a, b) { return a.CandidateId - b.CandidateId; })
          .map(function (c, i) { return { id: c.CandidateId, name: c.FullName, color: COLORS[i % COLORS.length] }; });
        buildBars();
      }
      ballots = tl.ballots;
      t0 = ballots.length ? ballots[0][0] - 60000 : Date.now() - 3600000;
      t1 = live ? Math.max(Date.now(), ballots.length ? ballots[ballots.length - 1][0] : 0)
                : (ballots.length ? ballots[ballots.length - 1][0] + 60000 : Date.now());
      drawChart();
      if (atEnd) slider.value = 1000;
      render(sliderToTime(Number(slider.value)));
      $('asof').textContent = 'Read from Azure SQL at ' + fmtTime.format(new Date()) + ' PKT · ' + (r.ms + tl.ms) + ' ms in the database' + (live ? ' · refreshing every 10 s' : '');
    }).catch(function (e) { $('asof').textContent = 'Could not load results: ' + e.message; });
  }

  load(true).then(function () {
    if (live) setInterval(function () { if (!playing && atEnd) load(false); }, 10000);
  });
})();
