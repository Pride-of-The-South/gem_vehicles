const statsCard   = document.getElementById('stats-card');
const vehMakeEl   = document.getElementById('veh-make');
const vehModelEl  = document.getElementById('veh-model');
const emblemText  = document.getElementById('make-emblem-text');

const valSpeed    = document.getElementById('val-speed');
const barSpeed    = document.getElementById('bar-speed');
const notchSpeed  = document.getElementById('notch-speed');

const valAccel    = document.getElementById('val-accel');
const barAccel    = document.getElementById('bar-accel');
const notchAccel  = document.getElementById('notch-accel');

const valAsphalt  = document.getElementById('val-asphalt');
const barAsphalt  = document.getElementById('bar-asphalt');
const notchAsph   = document.getElementById('notch-asphalt');

const valOffroad  = document.getElementById('val-offroad');
const barOffroad  = document.getElementById('bar-offroad');
const notchOff    = document.getElementById('notch-offroad');

const valStrength = document.getElementById('val-strength');
const barStrength = document.getElementById('bar-strength');
const notchStr    = document.getElementById('notch-strength');

const valOffRat   = document.getElementById('val-offroad-rating');
const valRoadRat  = document.getElementById('val-road-rating');

const actionBar   = document.getElementById('action-bar');
const actionLabel = document.getElementById('action-label');
const actionFill  = document.getElementById('action-fill');

const vehDebugEl  = document.getElementById('veh-debug');
const vdName      = document.getElementById('vd-name');
const vdPlate     = document.getElementById('vd-plate');
const vdOwner     = document.getElementById('vd-owner');
const vdLock      = document.getElementById('vd-lock');
const vdTier      = document.getElementById('vd-tier');
const vdAlarm     = document.getElementById('vd-alarm');
const vdTracker   = document.getElementById('vd-tracker');
const vdSlimJim   = document.getElementById('vd-slimjim');
const vdClass     = document.getElementById('vd-class');
const vdHealth    = document.getElementById('vd-health');
const vdSpeed     = document.getElementById('vd-speed');
const vdDoors     = document.getElementById('vd-doors');
const vdKey       = document.getElementById('vd-key');
const vdCmd       = document.getElementById('vd-cmd');

function setDebugField(el, text, tone) {
    if (!el) return;
    el.textContent = text ?? '-';
    el.className = 'vd-v' + (tone ? (' tone-' + tone) : '');
}

function updateDebugCard(data) {
    if (!vehDebugEl) return;
    if (!data || !data.show) {
        vehDebugEl.classList.remove('visible');
        return;
    }
    vdName.textContent  = data.title || 'UNKNOWN VEHICLE';
    vdPlate.textContent = data.plate || '--------';
    setDebugField(vdOwner,   data.owner,   data.ownerTone);
    setDebugField(vdLock,    data.lock,    data.lockTone);
    setDebugField(vdTier,    data.tier,    data.tierTone);
    setDebugField(vdAlarm,   data.alarm,   data.alarmTone);
    setDebugField(vdTracker, data.tracker, data.trackerTone);
    setDebugField(vdSlimJim, data.slimJim, data.slimJimTone);
    setDebugField(vdClass,   data.cls,     null);
    setDebugField(vdHealth,  data.health,  data.healthTone);
    setDebugField(vdSpeed,   data.speed,   data.speedTone);
    setDebugField(vdDoors,   data.doors,   null);
    if (vdKey && data.keyHint) vdKey.textContent = data.keyHint;
    if (vdCmd && data.cmdHint) vdCmd.textContent = data.cmdHint;
    vehDebugEl.classList.add('visible');
}

function titleCase(str) {
    if (!str) return '';
    return str.toLowerCase().replace(/\b\w/g, (c) => c.toUpperCase());
}

function setStat(valEl, barEl, notchEl, num) {
    const clamped = Math.max(0, Math.min(10, Number(num) || 0));
    const pct = (clamped * 10).toFixed(1) + '%';
    valEl.textContent = clamped.toFixed(1);
    barEl.style.width = pct;
    notchEl.style.left = pct;
}

function updateStatsCard(data) {
    if (!data || !data.show) {
        statsCard.classList.remove('visible');
        return;
    }
    const make = data.make || 'SAN ANDREAS';
    vehMakeEl.textContent  = make;
    vehModelEl.textContent = data.model || 'VEHICLE';
    emblemText.textContent = titleCase(make);

    setStat(valSpeed,    barSpeed,    notchSpeed, data.speed);
    setStat(valAccel,    barAccel,    notchAccel, data.acceleration);
    setStat(valAsphalt,  barAsphalt,  notchAsph,  data.asphalt);
    setStat(valOffroad,  barOffroad,  notchOff,   data.offroad);
    setStat(valStrength, barStrength, notchStr,   data.strength);

    valOffRat.textContent  = Math.round(data.offroadRating || 0);
    valRoadRat.textContent = Math.round(data.roadRating || 0);

    statsCard.classList.add('visible');
}

function updateActionBar(data) {
    if (!data || !data.show) {
        actionBar.classList.remove('visible');
        actionFill.style.width = '0%';
        return;
    }
    actionLabel.textContent = data.label || 'Working...';
    const raw = Number(data.progress) || 0;
    // Support both 0..1 fractions and 0..100 percentages cleanly (fixes instant-100% fill bug!)
    const pct = Math.max(0, Math.min(100, raw <= 1.0 ? raw * 100 : raw));
    actionFill.style.width = pct.toFixed(1) + '%';
    actionBar.classList.add('visible');
}

window.addEventListener('message', (event) => {
    const msg = event.data;
    if (!msg || !msg.action) return;

    if (msg.action === 'stats') {
        updateStatsCard(msg);
    } else if (msg.action === 'actionBar') {
        updateActionBar(msg);
    } else if (msg.action === 'vehDebug') {
        updateDebugCard(msg);
    }
});
