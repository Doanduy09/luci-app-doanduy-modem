// [VERIFIED-GOLDEN: mesh-3d-hardware-view-r252 | 2026-12-30 | DO NOT MODIFY UNLESS TARGETED]
'use strict';
'require baseclass';

var GENERIC_LABELS = {
	'router': true,
	'router chinh': true,
	'router phu': true,
	'router doanduy': true,
	'doanduy': true,
	'openwrt': true,
	'immortalwrt': true,
	'unknown': true,
	'mesh node': true,
	'generic mesh router': true
};

function stripAccents(str) {
	return String(str || '')
		.normalize ? String(str || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[đĐ]/g, 'd')
		: String(str || '');
}

function normalizeText(str) {
	return stripAccents(str)
		.toLowerCase()
		.replace(/[^a-z0-9]+/g, ' ')
		.trim()
		.replace(/\s+/g, ' ');
}

function slugifyModel(raw) {
	var clean = stripAccents(raw)
		.toLowerCase()
		.replace(/[^a-z0-9]+/g, '_')
		.replace(/^_+|_+$/g, '')
		.slice(0, 48)
		.replace(/_+$/g, '');
	if (!clean || clean.length < 2) return '';
	return clean;
}

function isValidIpv4(ip) {
	var m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(String(ip || '').trim());
	if (!m) return false;
	for (var i = 1; i <= 4; i++) {
		if (m[i].length > 1 && m[i].charAt(0) === '0') return false;
		var n = parseInt(m[i], 10);
		if (n < 0 || n > 255) return false;
	}
	return true;
}

function isSocVerifiedMatch(rawInput, dev, matchedBy) {
	if (matchedBy !== 'board_exact' && matchedBy !== 'model_exact') return false;
	if (!dev || typeof dev.chipset !== 'string' || !dev.chipset.trim()) return false;
	if (dev.chipset.indexOf('/') !== -1 || dev.chipset.indexOf('(') !== -1) return false;
	var norm = normalizeText(rawInput);
	if (!norm || norm.length < 4) return false;
	if (/^(ax|ac|be|n|wifi)\s*\d{3,5}(\s+(pro|plus|max|ultra|mesh|gaming|router))?$/i.test(norm)) return false;
	return true;
}

function isGenericOrEmptyLabel(raw) {
	var s = normalizeText(raw);
	if (!s || s.length < 4) return true;
	if (GENERIC_LABELS[s]) return true;
	// Reject bare IPv4 / IPv6 / MAC strings
	if (isValidIpv4(String(raw || '').trim()) || /^\d{1,3}( \d{1,3}){3}$/.test(s)) return true;
	if (/^([0-9a-f]{2} ){5}[0-9a-f]{2}$/.test(s)) return true;
	if (!/[a-z]/.test(s) && !/\d/.test(s)) return true;
	return false;
}

function isValidGlobalUnicastMac(mac) {
	var m = String(mac || '').trim().toLowerCase().replace(/-/g, ':');
	if (!/^[0-9a-f]{2}(:[0-9a-f]{2}){5}$/.test(m)) return '';
	if (m === '00:00:00:00:00:00' || m === 'ff:ff:ff:ff:ff:ff') return '';
	var firstByte = parseInt(m.slice(0, 2), 16);
	// Reject multicast (bit 0) and locally-administered/randomized (bit 1) MACs
	if ((firstByte & 0x03) !== 0) return '';
	return m;
}

var VARIANT_SUFFIXES = {
	'mini': true,
	'pro': true,
	'plus': true,
	'max': true,
	'ultra': true,
	'lite': true,
	'outdoor': true,
	'indoor': true,
	'wall': true,
	'poe': true,
	'se': true,
	'xt': true,
	'xl': true,
	'air': true,
	'nano': true,
	'pico': true,
	'gaming': true,
	'enterprise': true,
	'v2': true,
	'v3': true,
	'v4': true,
	'v5': true
};

function keywordMatchesBoundary(hayNorm, kwNorm) {
	if (!hayNorm || !kwNorm) return false;
	if (hayNorm === kwNorm) return true;
	var paddedHay = ' ' + hayNorm + ' ';
	var paddedKw = ' ' + kwNorm + ' ';
	var idx = paddedHay.indexOf(paddedKw);
	while (idx !== -1) {
		var after = paddedHay.slice(idx + paddedKw.length).trim();
		var nextTok = after ? after.split(' ')[0] : '';
		if (!nextTok || !VARIANT_SUFFIXES[nextTok]) return true;
		idx = paddedHay.indexOf(paddedKw, idx + 1);
	}
	return false;
}

function findExactMatch(text, devices) {
	var norm = normalizeText(text);
	if (!norm) return null;
	for (var i = 0; i < devices.length; i++) {
		var dev = devices[i];
		var kws = dev.match_keywords || [];
		for (var j = 0; j < kws.length; j++) {
			if (normalizeText(kws[j]) === norm) return dev;
		}
		if (normalizeText(dev.title) === norm) return dev;
	}
	return null;
}

function findBoundaryKeywordMatch(text, devices) {
	var norm = normalizeText(text);
	if (!norm) return null;
	var best = null;
	var bestLen = 0;
	var tieCount = 0;
	for (var i = 0; i < devices.length; i++) {
		var dev = devices[i];
		var kws = dev.match_keywords || [];
		var devBestLen = 0;
		for (var j = 0; j < kws.length; j++) {
			var kn = normalizeText(kws[j]);
			if (kn && keywordMatchesBoundary(norm, kn) && kn.length > devBestLen) {
				devBestLen = kn.length;
			}
		}
		if (devBestLen > bestLen) {
			best = dev;
			bestLen = devBestLen;
			tieCount = 1;
		} else if (devBestLen > 0 && devBestLen === bestLen) {
			tieCount++;
		}
	}
	if (!best) return null;
	// Only treat equal-length ties if unambiguous; deterministic fallback picks first only when tied on same device
	if (tieCount > 1 && bestLen < 6) return null;
	return best;
}

function buildOuiIndex(devices) {
	var map = Object.create(null);
	for (var i = 0; i < devices.length; i++) {
		var prefs = devices[i].mac_prefixes || [];
		for (var j = 0; j < prefs.length; j++) {
			var p = String(prefs[j] || '').trim().toLowerCase().replace(/-/g, ':');
			if (!p) continue;
			if (!map[p]) map[p] = [];
			if (map[p].indexOf(devices[i]) === -1) map[p].push(devices[i]);
		}
	}
	return map;
}

function resolveRouter(info, manifest, customMap) {
	var input = info || {};
	var devices = (manifest && Array.isArray(manifest.devices)) ? manifest.devices : [];
	var byId = Object.create(null);
	for (var i = 0; i < devices.length; i++) byId[devices[i].id] = devices[i];

	var fb = (manifest && manifest.fallbacks) || {};
	var basePath = (manifest && manifest.basePath) || '/luci-static/resources/doanduy/routers/';

	var rawBoard = String(input.board_name || input.boardName || '').trim();
	var rawModel = String(input.model || '').trim();
	var rawName = String(input.name || input.hostname || '').trim();
	var isRemoteMaster = !!input.isRemoteMaster;

	// If remote master reported only placeholder "Router Chính", do not substitute local board or trigger AUTO search
	var modelIsGeneric = isGenericOrEmptyLabel(rawModel);
	var boardIsGeneric = isGenericOrEmptyLabel(rawBoard);

	// Tier 0: Validated server-side custom cache
	if (customMap && typeof customMap === 'object') {
		var candSlugs = [];
		if (!boardIsGeneric) candSlugs.push(slugifyModel(rawBoard));
		if (!modelIsGeneric) candSlugs.push(slugifyModel(rawModel));
		for (var ci = 0; ci < candSlugs.length; ci++) {
			var cs = candSlugs[ci];
			if (cs && customMap[cs]) {
				var cRec = customMap[cs];
				return {
					id: cs,
					asset: '',
					assetUrl: '',
					isCustom: true,
					title: cRec.model || rawModel || cs,
					short: rawModel || cRec.model || cs,
					category: input.has5G ? 'cpe5g' : 'mesh',
					chipset: '',
					socVerified: false,
					matchedBy: 'custom_cache',
					needsAutoFetch: false,
					discoveryModel: ''
				};
			}
		}
	}

	var matched = null;
	var matchedBy = '';

	// Tier 1: Exact normalized DTS board_name alias -> boundary keyword match
	if (rawBoard && !boardIsGeneric) {
		var bExact = findExactMatch(rawBoard, devices);
		if (bExact) {
			matched = bExact;
			matchedBy = 'board_exact';
		} else {
			matched = findBoundaryKeywordMatch(rawBoard, devices);
			if (matched) matchedBy = 'board_name';
		}
	}

	// Tier 2: Exact normalized model alias -> boundary-aware model/name keyword match
	if (!matched && !isRemoteMaster && rawModel && !modelIsGeneric) {
		matched = findExactMatch(rawModel, devices);
		if (matched) matchedBy = 'model_exact';
	}
	if (!matched && rawModel && !modelIsGeneric) {
		matched = findExactMatch(rawModel, devices) || findBoundaryKeywordMatch(rawModel, devices);
		if (matched) matchedBy = 'model';
	}
	if (!matched && !isRemoteMaster && rawName && !isGenericOrEmptyLabel(rawName)) {
		matched = findBoundaryKeywordMatch(rawName, devices);
		if (matched) matchedBy = 'name';
	}

	// Tier 3: Unambiguous globally-administered unicast MAC OUI hint (weak hint)
	if (!matched && input.mac) {
		var cleanMac = isValidGlobalUnicastMac(input.mac);
		if (cleanMac) {
			var ouiIdx = buildOuiIndex(devices);
			var pref8 = cleanMac.slice(0, 8);
			var hits = ouiIdx[pref8] || [];
			if (hits.length === 1) {
				matched = hits[0];
				matchedBy = 'mac_oui';
			}
		}
	}

	// Tier 4: Role-based fallback + optional AUTO discovery flag
	if (!matched) {
		var roleHint = String(input.role || input.type || '').toLowerCase();
		var fbId = fb.mesh || 'sdmc_nr3053';
		if (input.isUsbTether || roleHint.indexOf('rndis') !== -1 || roleHint.indexOf('usb') !== -1) {
			fbId = fb.mobile5g || 'android_5g_usb';
		} else if (input.has5G || roleHint.indexOf('5g') !== -1 || roleHint.indexOf('cpe') !== -1 || /cpe|5g|nr\d{4}|zx7981|rm520/i.test(rawModel)) {
			fbId = fb.cpe5g || 'huawei_5g_cpe';
		} else if (roleHint.indexOf('gaming') !== -1 || /tuf|rog|rapture|nighthawk/i.test(rawModel)) {
			fbId = fb.gaming || 'asus_tuf_ax4200';
		}
		matched = byId[fbId] || devices[0] || {
			id: 'sdmc_nr3053',
			asset: 'sdmc_nr3053.json',
			title: 'Mesh Router',
			short: 'Mesh Router',
			category: 'mesh',
			chipset: ''
		};
		matchedBy = 'fallback';
	}

	var canDiscover = (matchedBy === 'fallback') && !modelIsGeneric && !(isRemoteMaster && modelIsGeneric);
	var assetFile = matched.asset || (matched.id + '.json');
	var socVerified = isSocVerifiedMatch(matchedBy === 'board_exact' ? rawBoard : rawModel, matched, matchedBy);

	return {
		id: matched.id,
		asset: assetFile,
		assetUrl: basePath + assetFile,
		isCustom: false,
		title: matched.title || matched.id,
		short: matched.short || matched.id,
		category: matched.category || 'mesh',
		chipset: matchedBy === 'fallback' ? '' : (matched.chipset || ''),
		socVerified: socVerified,
		matchedBy: matchedBy,
		needsAutoFetch: canDiscover,
		discoveryModel: canDiscover ? rawModel : ''
	};
}

return baseclass.extend({
	slugifyModel: slugifyModel,
	normalizeText: normalizeText,
	isGenericOrEmptyLabel: isGenericOrEmptyLabel,
	isValidGlobalUnicastMac: isValidGlobalUnicastMac,
	isValidIpv4: isValidIpv4,
	resolveRouter: resolveRouter
});
// [/VERIFIED-GOLDEN]
