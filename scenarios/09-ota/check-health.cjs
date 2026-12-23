const fs = require('node:fs');
const assert = require('node:assert/strict');
const src = fs.readFileSync('luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_ota.js', 'utf8');
const acl = JSON.parse(fs.readFileSync('luci-app-doanduy-modem/root/usr/share/rpcd/acl.d/luci-app-doanduy-modem.json'));
for (const role of Object.values(acl)) {
	if (role.read?.ubus?.['doanduy.ota']) assert(role.read.ubus['doanduy.ota'].includes('health'));
}
let fail = false, blob;
const sample = { ticks: 100, idle: 50, log_bytes: 512, ram_kb: 1000, available_kb: 60, load1: 0.5, cores: 2, tmp_kb: 1400, overlay_kb: -1,
	missing: 'arping stty secret', events: '350', nft_bridge: 'unknown', token: 'secret' };
const E = (tag, attrs, children) => ({tag, attrs, children, style: {}, addEventListener() {}, set textContent(v) { this.text = v; this.children = []; }, get textContent() { return this.text; }, appendChild(node) { this.children = node; }});
const rpc = { declare: ({method}) => () => method === 'health' && !fail ? Promise.resolve(sample) : Promise.reject(Error('mock')) };
const api = new Function('rpc', 'baseclass', 'E', 'URL', 'document', 'setTimeout', src)(
	rpc, {extend: x => x}, E, {createObjectURL(x) { blob = x; }}, {createElement: () => ({click() {}})}, () => {});
(async () => {
	const pane = api.renderPane({});
	pane._onShow();
	await new Promise(setImmediate);
	const box = pane.children[2];
	const view = JSON.stringify(box);
	for (const s of ['iputils-arping', 'coreutils-stty', 'WWAN chưa nhận IP', 'RAM khả dụng dưới', 'Chưa phục hồi']) assert(view.includes(s), s);
	assert(!view.includes('secret'));
	sample.ticks += 100;
	sample.idle += 70;
	await box.children.children.at(-2).attrs.click();
	assert(JSON.stringify(box).includes("CPU 30%"));
	box.children.children.at(-1).attrs.click();
	const download = await blob.text();
	assert(!download.includes('secret'));
	assert.equal(JSON.parse(download).events, '350');
	fail = true;
	await box.children.children.at(-2).attrs.click();
	assert.match(box.textContent, /Chưa đọc/);
	console.log('PASS health UI, ACL, alerts, export filtering and RPC failure');
})().catch(err => { console.error(err); process.exitCode = 1; });
