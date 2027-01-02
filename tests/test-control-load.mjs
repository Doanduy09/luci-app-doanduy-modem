// Run with node tests/test-control-load.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const source = readFileSync(new URL('../luci-app-doanduy-modem/htdocs/luci-static/resources/view/modem/control.js', import.meta.url), 'utf8');

function makeRuntime(mode, capModules) {
    let modem = 0, sentinel = 0;
    const imei = { textContent: 'IMEI: Chưa đọc IMEI' };
    let now = 0, firstPaint, ctx, mwanCtx, root;
    const timers = new Map(), ids = new Map(), calls = new Map(), shieldCalls = [];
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
    const pane = { renderPane() { return E('section'); } };
    const cardShieldMock = {
        renderCard(opts) {
            shieldCalls.push(opts);
            return E('div', { id: 'mock-shield-opt-card' });
        },
    };
    const modules = {
        'doanduy.tab_mesh': pane,
        'doanduy.tab_ota': pane,
        'doanduy.tab_mwan': { renderPane(c) { mwanCtx = c; return E('section'); } },
        'doanduy.tab_sms': { renderPane(c) { ctx = c; return { ...E('section'), querySelectorAll: () => [imei] }; } },
        'doanduy.tab_modem': { renderPane(c) { if (!ctx) ctx = c; modem++; return E('section'); } },
        'doanduy.tab_sentinel': { renderPane() { sentinel++; return E('section'); } },
        'doanduy.smarthome': pane,
        'doanduy.card_shield_opt': cardShieldMock,
    };
    const rpc = (slow, delay) => ({
        declare: ({ object, method }) => () => new Promise(resolve => {
            const key = object + '.' + method;
            calls.set(key, (calls.get(key) || 0) + 1);
            const result = {
                'doanduy.ota.capabilities': capModules ? { modules: capModules, sim_rpc: !!capModules.sms, wwan_manager: 'none' } : {},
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
    });
    const L = {
        require: name => modules[name] ? Promise.resolve(modules[name]) : Promise.reject(new Error('Unknown ' + name)),
    };
    async function flush() {
        for (let i = 0; i < 100; i++) {
            await new Promise(resolve => setImmediate(resolve));
            if (!timers.size) break;
            const [token, task] = [...timers].sort((a, b) => a[1].at - b[1].at)[0];
            timers.delete(token);
            now = task.at;
            task.fn();
        }
    }
    return {
        get state() { return { modem, sentinel, imei, now, firstPaint, ctx, mwanCtx, root, timers, ids, calls, shieldCalls, cardShieldMock }; },
        setFirstPaint() { firstPaint = now; },
        setRoot(r) { root = r; },
        schedule, flush,
        createView(slow, delay) {
            return runInNewContext('(function(){\n' + source + '\n})()', {
                view: { extend: v => v }, rpc: rpc(slow, delay), E, _: s => s, L,
                document: { getElementById: id => ids.get(id), createElement: E, head: E('head') },
                setTimeout: schedule, clearTimeout: token => timers.delete(token),
            });
        },
    };
}

async function simulate(slow, delay, mode = 'manual') {
    const rt = makeRuntime(mode, null);
    const view = rt.createView(slow, delay);
    const ready = Promise.resolve(view.load()).then(data => {
        assert.equal(rt.state.calls.size, 4);
        assert.equal(rt.state.calls.has('doanduy.ota.capabilities'), true);
        const root = view.render(data);
        rt.setRoot(root);
        assert.equal(rt.state.calls.size, 4);
        assert.equal(rt.state.mwanCtx.cardShieldOpt, rt.state.cardShieldMock);
        assert.equal(rt.state.shieldCalls.length, 0);
        rt.setFirstPaint();
        if (mode === 'wifi_only') {
            assert.equal(root.children[3].style.display, 'block');
            assert.equal(root.children[1].style.display, 'none');
        }
        if (mode === 'manual') rt.state.ctx.setActivePort('/dev/ttyUSB9');
        rt.schedule(() => {
            assert.equal(rt.state.calls.size, mode === 'wifi_only' ? 5 : 6);
            assert.equal(rt.state.calls.has('doanduy.vault.get'), false);
            assert.equal(rt.state.calls.has('doanduy.rf.getStatus'), mode !== 'wifi_only');
            rt.state.ctx.switchModemSubTab('rf');
            rt.state.ctx.switchModemSubTab('rf');
            rt.state.ids.get('tab-btn-sentinel').click();
            rt.state.ids.get('tab-btn-sentinel').click();
            if (mode === 'leave') root.isConnected = false;
        }, 10);
        rt.state.ids.get('tab-btn-mwan').click();
        rt.state.ids.get('tab-btn-modem-sim').click();
    });
    await rt.flush();
    const s = rt.state;
    assert.notEqual(s.firstPaint, undefined, 'view did not render');
    await ready;
    assert.ok(s.root);
    const left = mode === 'leave';
    assert.equal(s.ctx.getActivePort(), mode === 'manual' ? '/dev/ttyUSB9' :
        (mode === 'missing' || mode === 'wifi_only') ? '/dev/ttyUSB1' : '/dev/ttyUSB0');
    assert.equal(s.modem, left ? 0 : 1);
    assert.equal(s.sentinel, left || slow === 'doanduy.vault.get' ? 0 : 1);
    assert.equal(s.calls.size, 8);
    assert.equal(JSON.stringify(s.root.children[0]).includes('test-update'),
        !left && !(slow === 'doanduy.ota.status' && delay >= 3500));
    assert.equal(s.imei.textContent === 'IMEI: mock', !left && !(slow === 'doanduy.rf.getStatus' && delay >= 8500));
    assert.equal(s.timers.size, 0);
    for (const [key, count] of s.calls) assert.equal(count, 1, 'duplicate ' + key);
    return s.firstPaint;
}

async function simulateCap(name, capModules, expected) {
    const rt = makeRuntime('known', capModules);
    const view = rt.createView('normal', 100);
    const ready = Promise.resolve(view.load()).then(data => {
        const root = view.render(data);
        rt.setRoot(root);
        rt.setFirstPaint();
        assert.deepEqual(JSON.parse(JSON.stringify(rt.state.shieldCalls)), expected.shieldCalls);
        assert.equal(rt.state.calls.has('luci.sms-status.getAvailablePorts'), expected.ports);
        assert.equal(rt.state.calls.has('luci.sms-status.getSMSInfo'), expected.sms);
        assert.equal(rt.state.calls.has('doanduy.sim.getState'), expected.sim);
        assert.equal(rt.state.ids.has('tab-btn-modem-sim'), expected.modemTab);
        assert.equal(rt.state.ids.has('tab-btn-mwan'), expected.mwanTab);
        if (expected.shieldCalls.length) {
            assert.equal(rt.state.ids.has('mock-shield-opt-card'), true);
        }
        if (expected.clickRf) {
            rt.schedule(() => rt.state.ids.get('tab-btn-modem-sim').click(), 10);
        }
    });
    await rt.flush();
    await ready;
    assert.equal(rt.state.calls.has('doanduy.rf.getStatus'), expected.rf);
    if (expected.clickRf) assert.equal(rt.state.modem, 1);
    assert.equal(rt.state.timers.size, 0);
    console.log('cap:' + name, 'OK');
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
    assert.equal(elapsed, 200);
    console.log(key, delay, mode || 'manual', 'render at', elapsed, 'ms (virtual clock)');
}

await simulateCap('pure_mesh', { mesh: true, ota: true }, {
    shieldCalls: [{ hasAdshield: false, hasMwan: false }],
    ports: false, sms: false, sim: false, rf: false, modemTab: false, mwanTab: false,
});
await simulateCap('mesh_adshield', { mesh: true, ota: true, adshield: true }, {
    shieldCalls: [{ hasAdshield: true, hasMwan: false }],
    ports: false, sms: false, sim: false, rf: false, modemTab: false, mwanTab: false,
});
await simulateCap('rf_only', { mesh: true, ota: true, rf: true }, {
    shieldCalls: [{ hasAdshield: false, hasMwan: false }],
    ports: true, sms: false, sim: false, rf: true, modemTab: true, mwanTab: false, clickRf: true,
});
