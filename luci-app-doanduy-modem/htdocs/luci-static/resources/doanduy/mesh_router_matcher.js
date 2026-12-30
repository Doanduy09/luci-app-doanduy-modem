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

function canonicalizeBrandTokens(norm) {
	return String(norm || '')
		.replace(/\btp link\b/g, 'tplink')
		.replace(/\bgl inet\b/g, 'glinet')
		.replace(/\bd link\b/g, 'dlink')
		.replace(/\bwi fi\b/g, 'wifi')
		.replace(/\bfritz box\b/g, 'fritzbox')
		.replace(/\bfritz repeater\b/g, 'fritzrepeater')
		.replace(/\bwireless tag\b/g, 'wirelesstag')
		.replace(/\bair cube\b/g, 'aircube');
}

function normalizeText(str) {
	return canonicalizeBrandTokens(
		stripAccents(str)
			.toLowerCase()
			.replace(/[^a-z0-9]+/g, ' ')
			.trim()
			.replace(/\s+/g, ' ')
	);
}

function stripFirmwareAnnotations(raw) {
	var s = String(raw || '').trim();
	if (!s) return '';
	s = s.replace(/\((?:[^)]*\b(?:openwrt|immortalwrt|u-boot|uboot|ubootmod|layout|stock|5g\s*cpe|doan\s*bang\s*duy|doanduy|wi-?fi\s*[4567]e?|mesh|telenor|custom|mod)\b[^)]*)\)/gi, ' ');
	s = s.replace(/\s+\bwith\s+(?:motorcomm|realtek|marvell|aquantia|qca\d*|mt\d+|yt\d+)\b.*$/i, '');
	return s.replace(/\s+/g, ' ').trim();
}

function stripTrailingRevision(raw) {
	return String(raw || '').replace(/\s+\b(?:v[1-9](?:\.\d+)?|rev\.?\s*[a-z0-9]+)\s*$/i, '').trim();
}

function extractRevisionTokens(raw) {
	var norm = normalizeText(raw);
	if (!norm) return [];
	var m = norm.match(/\bv[1-9]\b/g);
	return m ? m : [];
}

function hasContradictoryRevision(rawA, rawB) {
	var ra = extractRevisionTokens(rawA);
	var rb = extractRevisionTokens(rawB);
	if (!ra.length || !rb.length) return false;
	for (var i = 0; i < ra.length; i++) {
		if (rb.indexOf(ra[i]) === -1) return true;
	}
	return false;
}

var BRAND_FAMILIES = [
	['tplink'],
	['asus'],
	['xiaomi', 'redmi'],
	['huawei', 'honor'],
	['zte'],
	['netgear'],
	['linksys'],
	['cudy'],
	['glinet'],
	['mikrotik'],
	['ubiquiti', 'unifi', 'aircube', 'litebeam', 'nanobeam', 'powerbeam'],
	['zyxel'],
	['dlink'],
	['tenda'],
	['totolink'],
	['mercusys'],
	['ruijie', 'reyee'],
	['h3c'],
	['jdcloud'],
	['cmcc'],
	['avm', 'fritzbox', 'fritzrepeater'],
	['keenetic'],
	['synology'],
	['google'],
	['friendlyarm', 'nanopi'],
	['bananapi'],
	['wavlink'],
	['wirelesstag'],
	['dasan'],
	['nokia'],
	['teltonika'],
	['viettel', 'sdmc'],
	['vnpt', 'igate'],
	['fpt', 'igate']
];

var OEM_COMPATIBLE_BRANDS = {
	viettel: { sdmc: true, zte: true, huawei: true, dasan: true },
	sdmc: { viettel: true },
	vnpt: { igate: true },
	fpt: { igate: true },
	igate: { vnpt: true, fpt: true }
};

function extractBrandTokens(text) {
	var norm = normalizeText(text);
	if (!norm) return [];
	var padded = ' ' + norm + ' ';
	var found = [];
	var seen = Object.create(null);
	for (var i = 0; i < BRAND_FAMILIES.length; i++) {
		var fam = BRAND_FAMILIES[i];
		for (var j = 0; j < fam.length; j++) {
			var tok = fam[j];
			if (padded.indexOf(' ' + tok + ' ') !== -1 && !seen[tok]) {
				seen[tok] = true;
				found.push(tok);
			}
		}
	}
	return found;
}

function brandTokensCompatible(tokA, tokB) {
	if (tokA === tokB) return true;
	if (OEM_COMPATIBLE_BRANDS[tokA] && OEM_COMPATIBLE_BRANDS[tokA][tokB]) return true;
	if (OEM_COMPATIBLE_BRANDS[tokB] && OEM_COMPATIBLE_BRANDS[tokB][tokA]) return true;
	for (var i = 0; i < BRAND_FAMILIES.length; i++) {
		var fam = BRAND_FAMILIES[i];
		if (fam.indexOf(tokA) !== -1 && fam.indexOf(tokB) !== -1) return true;
	}
	return false;
}

function hasBrandConflict(inputTexts, dev) {
	var inTokens = [];
	var list = Array.isArray(inputTexts) ? inputTexts : [inputTexts];
	for (var i = 0; i < list.length; i++) {
		var ts = extractBrandTokens(list[i]);
		for (var j = 0; j < ts.length; j++) {
			if (inTokens.indexOf(ts[j]) === -1) inTokens.push(ts[j]);
		}
	}
	if (!inTokens.length) return false;
	var devTokens = extractBrandTokens((dev && dev.id ? dev.id : '') + ' ' + (dev && dev.title ? dev.title : ''));
	if (!devTokens.length) return false;
	for (var a = 0; a < inTokens.length; a++) {
		for (var b = 0; b < devTokens.length; b++) {
			if (brandTokensCompatible(inTokens[a], devTokens[b])) return false;
		}
	}
	return true;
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

function findUniqueStrippedTitleMatch(text, devices) {
	var norm = normalizeText(text);
	if (!norm || norm.length < 4) return null;
	var hits = [];
	var seen = Object.create(null);
	for (var i = 0; i < devices.length; i++) {
		var dev = devices[i];
		var bareTitle = String(dev.title || '').replace(/\s*\([^)]*\)\s*/g, ' ').replace(/\s+/g, ' ').trim();
		if (bareTitle && normalizeText(bareTitle) === norm && !seen[dev.id]) {
			seen[dev.id] = true;
			hits.push(dev);
		}
	}
	return hits.length === 1 ? hits[0] : null;
}

function findUniqueRevisionStrippedMatch(revStrippedText, devices, conflictSources) {
	var norm = normalizeText(revStrippedText);
	if (!norm || norm.length < 4) return null;
	var hits = [];
	var seen = Object.create(null);
	for (var i = 0; i < devices.length; i++) {
		var dev = devices[i];
		if (hasBrandConflict(conflictSources, dev)) continue;
		var matchedDev = false;
		var titleNorm = normalizeText(dev.title);
		var titleNoRev = normalizeText(stripTrailingRevision(dev.title));
		var bareTitle = String(dev.title || '').replace(/\s*\([^)]*\)\s*/g, ' ').replace(/\s+/g, ' ').trim();
		var bareNoRev = normalizeText(stripTrailingRevision(bareTitle));
		if (titleNorm === norm || titleNoRev === norm || bareNoRev === norm) {
			matchedDev = true;
		}
		var kws = dev.match_keywords || [];
		for (var j = 0; !matchedDev && j < kws.length; j++) {
			var kn = normalizeText(kws[j]);
			var knNoRev = normalizeText(stripTrailingRevision(kws[j]));
			if (kn === norm || knNoRev === norm) matchedDev = true;
		}
		if (matchedDev && !seen[dev.id]) {
			seen[dev.id] = true;
			hits.push(dev);
		}
	}
	return hits.length === 1 ? hits[0] : null;
}

function findBoundaryKeywordMatch(text, devices, conflictSources) {
	var norm = normalizeText(text);
	if (!norm) return null;
	var best = null;
	var bestLen = 0;
	var tieCount = 0;
	for (var i = 0; i < devices.length; i++) {
		var dev = devices[i];
		if (conflictSources && hasBrandConflict(conflictSources, dev)) continue;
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
	var cleanedModel = stripFirmwareAnnotations(rawModel);
	var conflictSources = [rawBoard, rawModel].filter(Boolean);

	var matched = null;
	var matchedBy = '';

	// Pass 1 (Priority 1): Exact DTS board_name / exact model (BEFORE custom_cache; non-generic remote model allowed!)
	if (rawBoard && !boardIsGeneric) {
		var bExact = findExactMatch(rawBoard, devices);
		if (bExact) {
			matched = bExact;
			matchedBy = 'board_exact';
		}
	}
	if (!matched && rawModel && !modelIsGeneric) {
		var mExact = findExactMatch(rawModel, devices);
		if (mExact && (!rawBoard || boardIsGeneric || !hasBrandConflict([rawBoard], mExact))) {
			matched = mExact;
			matchedBy = 'model_exact';
		}
	}
	if (!matched && rawBoard && !boardIsGeneric) {
		matched = findBoundaryKeywordMatch(rawBoard, devices, [rawBoard]);
		if (matched) matchedBy = 'board_name';
	}

	// Tier 1.5: Validated server-side custom cache (checked after Pass 1 exact catalog confirmation)
	if (!matched && customMap && typeof customMap === 'object') {
		var candSlugs = [];
		if (!boardIsGeneric) candSlugs.push(slugifyModel(rawBoard));
		if (!modelIsGeneric) candSlugs.push(slugifyModel(rawModel));
		if (cleanedModel && !isGenericOrEmptyLabel(cleanedModel)) {
			var csClean = slugifyModel(cleanedModel);
			if (csClean && candSlugs.indexOf(csClean) === -1) candSlugs.push(csClean);
		}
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

	// Pass 2 (Priority 2): Cleaned firmware-annotation & unambiguous single-target revision-stripped chassis match (socVerified=false)
	if (!matched && rawBoard && !boardIsGeneric) {
		matched = findUniqueStrippedTitleMatch(rawBoard, devices);
		if (matched) matchedBy = 'board_name';
		if (!matched) {
			var bRevStripped = stripTrailingRevision(rawBoard);
			if (bRevStripped && bRevStripped !== rawBoard && !isGenericOrEmptyLabel(bRevStripped)) {
				matched = findUniqueRevisionStrippedMatch(bRevStripped, devices, [rawBoard]);
				if (matched) matchedBy = 'board_name';
			}
		}
	}
	if (!matched && rawModel && !modelIsGeneric) {
		matched = findExactMatch(rawModel, devices);
		if (matched) matchedBy = 'model';
		if (!matched && cleanedModel && !isGenericOrEmptyLabel(cleanedModel)) {
			matched = findExactMatch(cleanedModel, devices)
				|| findUniqueStrippedTitleMatch(cleanedModel, devices)
				|| findBoundaryKeywordMatch(cleanedModel, devices, conflictSources);
			if (matched) matchedBy = 'model';
		}
		if (!matched) {
			matched = findBoundaryKeywordMatch(rawModel, devices, conflictSources);
			if (matched) matchedBy = 'model';
		}
		if (!matched && cleanedModel && !isGenericOrEmptyLabel(cleanedModel)) {
			var revStripped = stripTrailingRevision(cleanedModel);
			if (revStripped && revStripped !== cleanedModel && !isGenericOrEmptyLabel(revStripped)) {
				matched = findUniqueRevisionStrippedMatch(revStripped, devices, conflictSources);
				if (matched) matchedBy = 'model_chassis';
			}
		}
	}

	// Pass 3 (Priority 3): Hostname & unique global unicast MAC OUI with Brand Conflict Guard (socVerified=false)
	if (!matched && !isRemoteMaster && rawName && !isGenericOrEmptyLabel(rawName)) {
		matched = findBoundaryKeywordMatch(rawName, devices, conflictSources);
		if (matched) matchedBy = 'name';
	}
	if (!matched && input.mac) {
		var cleanMac = isValidGlobalUnicastMac(input.mac);
		if (cleanMac) {
			var ouiIdx = buildOuiIndex(devices);
			var pref8 = cleanMac.slice(0, 8);
			var hits = ouiIdx[pref8] || [];
			if (hits.length === 1 && !hasBrandConflict([rawBoard, rawModel, rawName], hits[0])) {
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
	var socVerified = isSocVerifiedMatch(matchedBy === 'board_exact' ? rawBoard : rawModel, matched, matchedBy)
		&& !hasContradictoryRevision(rawBoard, rawModel)
		&& !(rawBoard && !boardIsGeneric && hasBrandConflict([rawBoard], matched))
		&& !(rawModel && !modelIsGeneric && hasBrandConflict([rawModel], matched));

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
	stripFirmwareAnnotations: stripFirmwareAnnotations,
	cleanModelForQuery: stripFirmwareAnnotations,
	isGenericOrEmptyLabel: isGenericOrEmptyLabel,
	isValidGlobalUnicastMac: isValidGlobalUnicastMac,
	isValidIpv4: isValidIpv4,
	resolveRouter: resolveRouter
});
// [/VERIFIED-GOLDEN]
