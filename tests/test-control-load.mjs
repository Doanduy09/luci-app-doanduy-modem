// Run with node tests/test-control-load.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const source = readFileSync(new URL('../luci-app-doanduy-modem/htdocs/luci-static/resources/view/modem/control.js', import.meta.url), 'utf8');

async function simulate(slow, delay, mode = 'manual') {
    let modem = 0, sentinel = 0;
    const imei = { textContent: 'IMEI: Chưa đọc IMEI' };
    let now = 0, firstPaint, ctx, root;
    const timers = new Map(), ids = new Map(), calls = new Map();
    function schedule(fn, ms = 0) {
        const token = {};
        timers.set(token, { at: now + ms, fn });
        return token;
    }
    function E(tag, attrs = {}, children = []) {
        const style = {};
        if (typeof attrs?.style === 'string') {
            for (const pair of attrs.style.split(';')) {
                const i = pair.indexOf(':');
                if (i > 0) style[pair.slice(0, i).trim().replace(/-([a-z])/g, (_, c) => c.toUpperCase())] = pair.slice(i + 1).trim();
            }
        }
        const node = {
            tag, style, isConnected: true, children: [].concat(children),
            click: attrs?.click,
            appendChild(child) { this.children.push(child); return child; },
            replaceChildren(...items) { this.children = items; },
        };
        if (attrs?.id) ids.set(attrs.id, node);
        return node;
    }
    const rpc = {
        declare: ({ object, method }) => () => new Promise(resolve => {
            const key = object + '.' + method;
            calls.set(key, (calls.get(key) || 0) + 1);
            const result = {
                'luci.sms-status.getAvailablePorts': mode === 'wifi_only'
                    ? { current_port: '', ports: [], available_ports: [], modems: [], lsusb_wwan: { detected: false } }
                    : mode === 'missing'
                        ? { current_port: '', lsusb_wwan: { detected: true } }
                        : { current_port: '/dev/ttyUSB0' },
                'doanduy.rf.getStatus': { imei: 'mock', at_probe_ok: true, at_port: '/dev/ttyUSB1' },
                'doanduy.ota.status': { state: { app: { update_available: true, latest: 'test-update' } } },
            }[key] || {};
            if (key !== slow || Number.isFinite(delay))
                schedule(() => resolve(result), key === slow ? delay : 100);
        }),
    };
    const pane = { renderPane() { return E('section'); } };
    const view = runInNewContext('(function(){\n' + source + '\n})()', {
        view: { extend: v => v }, rpc, E, _: s => s,
        document: { getElementById: id => ids.get(id), createElement: E, head: E('head') },
        setTimeout: schedule, clearTimeout: token => timers.delete(token),
        tabSms: { renderPane(c) { ctx = c; return { ...E('section'), querySelectorAll: () => [imei] }; } },
        tabMwan: pane, tabMesh: pane,
        tabModem: { renderPane() { modem++; return E('section'); } },
        tabSentinel: { renderPane() { sentinel++; return E('section'); } }, smarthome: pane, tabOta: pane,
    });
    const ready = Promise.resolve(view.load()).then(data => {
        assert.equal(calls.size, 3);
        root = view.render(data);
        assert.equal(calls.size, 3);
        firstPaint = now;
        if (mode === 'wifi_only') {
            assert.equal(root.children[3].style.display, 'block');
            assert.equal(root.children[1].style.display, 'none');
        }
        if (mode === 'manual') ctx.setActivePort('/dev/ttyUSB9');
        schedule(() => {
            assert.equal(calls.size, mode === 'wifi_only' ? 4 : 5);
            assert.equal(calls.has('doanduy.vault.get'), false);
            assert.equal(calls.has('doanduy.rf.getStatus'), mode !== 'wifi_only');
            ctx.switchModemSubTab('rf');
            ctx.switchModemSubTab('rf');
            ids.get('tab-btn-sentinel').click();
            ids.get('tab-btn-sentinel').click();
            if (mode === 'leave') root.isConnected = false;
        }, 10);
        ids.get('tab-btn-mwan').click();
        ids.get('tab-btn-modem-sim').click();
    });
    for (let i = 0; i < 100; i++) {
        await new Promise(resolve => setImmediate(resolve));
        if (!timers.size) break;
        const [token, task] = [...timers].sort((a,b) => a[1].at - b[1].at)[0];
        timers.delete(token);
        now = task.at;
        task.fn();
    }
    assert.notEqual(firstPaint, undefined, 'view did not render');
    await ready;
    assert.ok(root);
    const left = mode === 'leave';
    assert.equal(ctx.getActivePort(), mode === 'manual' ? '/dev/ttyUSB9' :
        (mode === 'missing' || mode === 'wifi_only') ? '/dev/ttyUSB1' : '/dev/ttyUSB0');
    assert.equal(modem, left ? 0 : 1);
    assert.equal(sentinel, left || slow === 'doanduy.vault.get' ? 0 : 1);
    assert.equal(calls.size, 7);
    assert.equal(JSON.stringify(root.children[0]).includes('test-update'),
        !left && !(slow === 'doanduy.ota.status' && delay >= 3500));
    assert.equal(imei.textContent === 'IMEI: mock', !left && !(slow === 'doanduy.rf.getStatus' && delay >= 8500));
    assert.equal(timers.size, 0);
    for (const [key, count] of calls) assert.equal(count, 1, 'duplicate ' + key);
    return firstPaint;
}

for (const [key, delay, mode] of [
    ['normal', 100, 'known'],
    ['normal', 100, 'missing'],
    ['normal', 100, 'wifi_only'],
    ['normal', 100, 'leave'],
    ['doanduy.ota.status', Infinity],
    ['doanduy.ota.status', 2200],
    ['doanduy.rf.getStatus', Infinity],
    ['doanduy.rf.getStatus', 2200],
    ['doanduy.remote.status', Infinity],
    ['doanduy.vault.get', Infinity],
]) {
    const elapsed = await simulate(key, delay, mode);
    assert.equal(elapsed, 100);
    console.log(key, delay, mode || 'manual', 'render at', elapsed, 'ms (virtual clock)');
}
