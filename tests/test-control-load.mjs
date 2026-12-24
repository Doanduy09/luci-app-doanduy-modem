// Run with node tests/test-control-load.mjs
// Default verifies r221. --require-responsive checks the target render time.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const source = readFileSync(new URL('../luci-app-doanduy-modem/htdocs/luci-static/resources/view/modem/control.js', import.meta.url), 'utf8');
const baseline = !process.argv.includes('--require-responsive');

async function simulate(slow, delay) {
    let now = 0, firstPaint, ctx, root;
    const timers = new Map(), ids = new Map(), calls = new Map();
    function schedule(fn, ms = 0) {
        const token = {};
        timers.set(token, { at: now + ms, fn });
        return token;
    }
    function E(tag, attrs = {}, children = []) {
        const node = {
            tag, style: {}, isConnected: true, children: [].concat(children),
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
                'luci.sms-status.getAvailablePorts': { current_port: '/dev/ttyUSB0' },
                'doanduy.rf.getStatus': { at_probe_ok: true, at_port: '/dev/ttyUSB1' },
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
        tabSms: { renderPane(c) { ctx = c; return E('section'); } },
        tabMwan: pane, tabMesh: pane, tabModem: pane, tabSentinel: pane, smarthome: pane, tabOta: pane,
    });
    const ready = Promise.resolve(view.load()).then(data => {
        root = view.render(data);
        firstPaint = now;
        ctx.setActivePort('/dev/ttyUSB9');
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
    assert.equal(ctx.getActivePort(), '/dev/ttyUSB9', 'late RF changed user selection');
    assert.equal(timers.size, 0);
    for (const [key, count] of calls) assert.equal(count, 1, 'duplicate ' + key);
    return firstPaint;
}

const cases = [
    ['normal', 100, 100],
    ['doanduy.ota.status', Infinity, 3500],
    ['doanduy.rf.getStatus', Infinity, 8500],
    ['doanduy.rf.getStatus', 2200, 2200],
    ['doanduy.remote.status', Infinity, 4000],
    ['doanduy.vault.get', Infinity, 4500],
];
const results = [];
for (const [key, delay, expected] of cases) {
    const elapsed = await simulate(key, delay);
    console.log(key, delay, 'render at', elapsed, 'ms (virtual clock)');
    results.push(elapsed);
}
assert.deepEqual(results, cases.map(([, , ms]) => baseline ? ms : 100));
