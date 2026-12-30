// [VERIFIED-GOLDEN: mesh-3d-hardware-view-r252 | 2026-12-30 | DO NOT MODIFY UNLESS TARGETED]
'use strict';
'require baseclass';

var ALLOWED_THUMB_RX = /^https:\/\/ts(?:e)?[1-4]\.mm\.bing\.net\/th\?id=OIP\.[A-Za-z0-9_-]+$/;
var SAFE_DATAURL_RX = /^data:image\/(webp|png);base64,[A-Za-z0-9+/=]+$/;
var MAX_THUMB_BYTES = 262144; // 256 KiB
var MAX_PROBE_SIDE = 200;
var MAX_CUTOUT_INPUT_SIDE = 480;
var MAX_OUT_DIM = 185;
var MAX_DATAURL_LEN = 43000; // <= ~32 KiB binary
var NEG_CACHE_TTL_MS = 7200 * 1000; // 2 hours (synced with Lua & mesh_3d.js)
var clientNegCache = Object.create(null);

function sanitizeModelForSearch(rawModel) {
	var s = String(rawModel || '').trim();
	if (s.normalize) {
		s = s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[đĐ]/g, 'd');
	}
	// Strip MAC addresses, IPv4, IPv6 fragments, control chars, and common user tags
	s = s.replace(/\b([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b/g, ' ');
	s = s.replace(/\b\d{1,3}(?:\.\d{1,3}){3}\b/g, ' ');
	s = s.replace(/\b(?:[0-9A-Fa-f]{1,4}:){2,}[0-9A-Fa-f:]*\b/g, ' ');
	s = s.replace(/[\x00-\x1f\x7f"';<>\\|`$]/g, ' ');
	s = s.replace(/[^A-Za-z0-9 +._-]/g, ' ');
	s = s.replace(/\s+/g, ' ').trim().slice(0, 48);
	var low = s.toLowerCase();
	if (s.length < 4 || !/[a-z0-9]/i.test(s)) return '';
	if (/^(router(\s+(chinh|phu|doanduy|ph|ch\s*nh))?|doanduy|openwrt|immortalwrt|unknown|mesh(\s+node)?)$/.test(low)) {
		return '';
	}
	return s;
}

function isAllowedThumbnailUrl(url) {
	return ALLOWED_THUMB_RX.test(String(url || ''));
}

function isSafeRasterDataUrl(url) {
	var s = String(url || '');
	return s.length <= MAX_DATAURL_LEN && SAFE_DATAURL_RX.test(s);
}

function markNegative(slug, nowFn) {
	if (!slug) return;
	var now = (typeof nowFn === 'function') ? nowFn() : Date.now();
	clientNegCache[slug] = now;
	try {
		if (typeof sessionStorage !== 'undefined') {
			sessionStorage.setItem('dd_icon_neg_' + slug, String(now));
		}
	} catch (e) {}
}

function clearNegative(slug) {
	if (!slug) return;
	delete clientNegCache[slug];
	try {
		if (typeof sessionStorage !== 'undefined') {
			sessionStorage.removeItem('dd_icon_neg_' + slug);
		}
	} catch (e) {}
}

function isNegativeCached(slug, serverNegMap, nowFn) {
	if (!slug) return false;
	var now = (typeof nowFn === 'function') ? nowFn() : Date.now();
	if (clientNegCache[slug] && (now - clientNegCache[slug]) < NEG_CACHE_TTL_MS) return true;
	if (serverNegMap && serverNegMap[slug]) {
		var srvMs = Number(serverNegMap[slug]) * 1000;
		if (srvMs > 0 && (now - srvMs) < NEG_CACHE_TTL_MS) return true;
	}
	try {
		if (typeof sessionStorage !== 'undefined') {
			var v = Number(sessionStorage.getItem('dd_icon_neg_' + slug) || 0);
			if (v > 0 && (now - v) < NEG_CACHE_TTL_MS) {
				clientNegCache[slug] = v;
				return true;
			}
		}
	} catch (e) {}
	return false;
}

function isWhiteOrAlpha(r, g, b, a, lumThresh, satMax) {
	if (a < 28) return true;
	var lum = (r * 3 + g * 6 + b) / 10;
	var sat = Math.max(r, g, b) - Math.min(r, g, b);
	return lum >= lumThresh && sat <= satMax;
}

function scoreStudioCandidate(rgba, w, h) {
	if (!w || !h || w < 64 || h < 64) return { score: 0, reason: 'too_small' };

	var borderTotal = 0;
	var borderClean = 0;
	var borderBanner = 0;
	var borderAlpha = 0;

	function sample(x, y) {
		var i = (y * w + x) * 4;
		var r = rgba[i], g = rgba[i + 1], b = rgba[i + 2], a = rgba[i + 3];
		borderTotal++;
		if (a < 30) { borderClean++; borderAlpha++; return; }
		var lum = (r * 3 + g * 6 + b) / 10;
		var sat = Math.max(r, g, b) - Math.min(r, g, b);
		if (lum >= 232 && sat <= 24) borderClean++;
		else if (sat >= 65) borderBanner++;
	}

	var stepX = Math.max(1, Math.floor(w / 50));
	var stepY = Math.max(1, Math.floor(h / 50));
	for (var x = 0; x < w; x += stepX) { sample(x, 0); if (h > 1) sample(x, h - 1); }
	for (var y = 0; y < h; y += stepY) { sample(0, y); if (w > 1) sample(w - 1, y); }

	var borderPurity = borderClean / Math.max(1, borderTotal);
	var bannerRatio = borderBanner / Math.max(1, borderTotal);
	var alphaRatio = borderAlpha / Math.max(1, borderTotal);

	if (borderPurity < 0.72) return { score: Math.round(borderPurity * 35), borderPurity: borderPurity, reason: 'dirty_border' };
	if (bannerRatio > 0.08) return { score: 15, borderPurity: borderPurity, bannerRatio: bannerRatio, reason: 'promo_banner' };

	var fgCount = 0;
	var sampleCount = 0;
	var gs = Math.max(2, Math.floor(Math.min(w, h) / 40));
	for (var yy = gs; yy < h - gs; yy += gs) {
		for (var xx = gs; xx < w - gs; xx += gs) {
			var idx = (yy * w + xx) * 4;
			sampleCount++;
			if (!isWhiteOrAlpha(rgba[idx], rgba[idx + 1], rgba[idx + 2], rgba[idx + 3], 242, 18)) fgCount++;
		}
	}
	var fgRatio = fgCount / Math.max(1, sampleCount);
	if (fgRatio < 0.06 || fgRatio > 0.85) return { score: 25, borderPurity: borderPurity, fgRatio: fgRatio, reason: 'bad_framing' };

	var score = borderPurity * 65;
	if (alphaRatio > 0.55) score += 20;
	var idealDist = Math.abs(fgRatio - 0.36);
	score += Math.max(0, 15 - idealDist * 30);
	var ar = Math.max(w / h, h / w);
	if (ar > 2.1) score -= 18;
	else if (ar < 1.45) score += 5;

	return {
		score: Math.max(0, Math.min(100, Math.round(score))),
		borderPurity: Number(borderPurity.toFixed(2)),
		fgRatio: Number(fgRatio.toFixed(2)),
		transparent: alphaRatio > 0.55,
		reason: 'ok'
	};
}

function encodeCanvasSafe(canvas) {
	var dataUrl = '';
	try {
		dataUrl = canvas.toDataURL('image/webp', 0.84);
		if (dataUrl.indexOf('data:image/webp;base64,') !== 0) dataUrl = '';
	} catch (e) { dataUrl = ''; }
	if (!dataUrl || dataUrl.length > MAX_DATAURL_LEN) {
		try {
			var pngUrl = canvas.toDataURL('image/png');
			if (pngUrl.indexOf('data:image/png;base64,') === 0 && pngUrl.length <= MAX_DATAURL_LEN) {
				dataUrl = pngUrl;
			}
		} catch (e2) {}
	}
	return isSafeRasterDataUrl(dataUrl) ? dataUrl : '';
}

function floodCutoutAndTrim(imgEl, maxDim) {
	var natW = imgEl.naturalWidth || imgEl.width || 0;
	var natH = imgEl.naturalHeight || imgEl.height || 0;
	if (!natW || !natH) return { ok: false, reason: 'invalid_dims' };

	// Strictly bound BOTH width and height to prevent tall-image canvas spikes
	var scaleIn = Math.min(1, MAX_CUTOUT_INPUT_SIDE / Math.max(natW, natH));
	var srcW = Math.max(1, Math.round(natW * scaleIn));
	var srcH = Math.max(1, Math.round(natH * scaleIn));

	var c = document.createElement('canvas');
	c.width = srcW;
	c.height = srcH;
	var ctx = c.getContext('2d', { willReadFrequently: true });
	ctx.drawImage(imgEl, 0, 0, srcW, srcH);

	var imgData = ctx.getImageData(0, 0, srcW, srcH);
	var d = imgData.data;
	var total = srcW * srcH;

	// Check if image already has native transparency on border
	var borderTotal = 0, borderAlpha = 0, preFg = 0;
	for (var bx = 0; bx < srcW; bx += 4) {
		borderTotal += 2;
		if (d[bx * 4 + 3] < 30) borderAlpha++;
		if (d[((srcH - 1) * srcW + bx) * 4 + 3] < 30) borderAlpha++;
	}
	for (var pIdx = 0; pIdx < total; pIdx += 4) {
		var pi = pIdx * 4;
		if (!isWhiteOrAlpha(d[pi], d[pi + 1], d[pi + 2], d[pi + 3], 242, 18)) preFg++;
	}
	var nativeTransparent = (borderTotal > 0 && (borderAlpha / borderTotal) > 0.55);

	var minX = srcW, minY = srcH, maxX = 0, maxY = 0;
	var postOpaque = 0;

	if (!nativeTransparent) {
		var bg = new Uint8Array(total);
		var queue = new Int32Array(total);
		var qHead = 0, qTail = 0;

		function isBg(px, py) {
			var i = (py * srcW + px) * 4;
			return isWhiteOrAlpha(d[i], d[i + 1], d[i + 2], d[i + 3], 242, 18);
		}
		function push(px, py) {
			var idx = py * srcW + px;
			if (bg[idx]) return;
			if (isBg(px, py)) { bg[idx] = 1; queue[qTail++] = idx; }
		}

		for (var x = 0; x < srcW; x++) { push(x, 0); push(x, srcH - 1); }
		for (var y = 0; y < srcH; y++) { push(0, y); push(srcW - 1, y); }

		while (qHead < qTail) {
			var p = queue[qHead++];
			var cx = p % srcW;
			var cy = (p - cx) / srcW;
			if (cx > 0) push(cx - 1, cy);
			if (cx < srcW - 1) push(cx + 1, cy);
			if (cy > 0) push(cx, cy - 1);
			if (cy < srcH - 1) push(cx, cy + 1);
		}

		for (var yy = 0; yy < srcH; yy++) {
			for (var xx = 0; xx < srcW; xx++) {
				var idx = yy * srcW + xx;
				var i = idx * 4;
				if (bg[idx]) {
					d[i + 3] = 0;
				} else {
					var near = (xx > 0 && bg[idx - 1]) || (xx < srcW - 1 && bg[idx + 1]) || (yy > 0 && bg[idx - srcW]) || (yy < srcH - 1 && bg[idx + srcW]);
					if (near) {
						var lum = (d[i] * 3 + d[i + 1] * 6 + d[i + 2]) / 10;
						var sat = Math.max(d[i], d[i + 1], d[i + 2]) - Math.min(d[i], d[i + 1], d[i + 2]);
						if (lum > 220 && sat < 22) d[i + 3] = Math.round(((242 - lum) / 22) * 255);
					}
				}
				if (d[i + 3] > 32) {
					postOpaque++;
					if (xx < minX) minX = xx; if (xx > maxX) maxX = xx;
					if (yy < minY) minY = yy; if (yy > maxY) maxY = yy;
				}
			}
		}
		ctx.putImageData(imgData, 0, 0);
	} else {
		for (var ny = 0; ny < srcH; ny++) {
			for (var nx = 0; nx < srcW; nx++) {
				var ni = (ny * srcW + nx) * 4;
				if (d[ni + 3] > 32) {
					postOpaque++;
					if (nx < minX) minX = nx; if (nx > maxX) maxX = nx;
					if (ny < minY) minY = ny; if (ny > maxY) maxY = ny;
				}
			}
		}
	}

	// Foreground retention guard (prevents hollowed-out white routers or uncut rectangles)
	var opaqueRatio = postOpaque / Math.max(1, total);
	var preFgFull = preFg * 4;
	if (maxX <= minX || maxY <= minY || opaqueRatio < 0.05 || opaqueRatio > 0.88) {
		return { ok: false, reason: 'foreground_lost', opaqueRatio: Number(opaqueRatio.toFixed(2)) };
	}
	if (!nativeTransparent && preFgFull > 0 && (postOpaque / preFgFull) < 0.12) {
		return { ok: false, reason: 'foreground_eroded', opaqueRatio: Number(opaqueRatio.toFixed(2)) };
	}

	var pad = 4;
	minX = Math.max(0, minX - pad);
	minY = Math.max(0, minY - pad);
	maxX = Math.min(srcW - 1, maxX + pad);
	maxY = Math.min(srcH - 1, maxY + pad);
	var cw = maxX - minX + 1;
	var ch = maxY - minY + 1;
	if (cw < 16 || ch < 16) {
		return { ok: false, reason: 'fragmented_remnant', opaqueRatio: Number(opaqueRatio.toFixed(2)) };
	}
	var bboxFill = postOpaque / Math.max(1, cw * ch);
	if (bboxFill < 0.12) {
		return { ok: false, reason: 'fragmented_remnant', bboxFill: Number(bboxFill.toFixed(2)) };
	}
	var trimAr = cw / ch;
	if (trimAr < 0.24 || trimAr > 3.8) {
		return { ok: false, reason: 'extreme_aspect_ratio', aspectRatio: Number(trimAr.toFixed(2)) };
	}
	var outMax = maxDim || MAX_OUT_DIM;
	var sc = Math.min(1, outMax / Math.max(cw, ch));
	var tw = Math.max(16, Math.round(cw * sc));
	var th = Math.max(16, Math.round(ch * sc));

	var out = document.createElement('canvas');
	out.width = tw;
	out.height = th;
	out.getContext('2d').drawImage(c, minX, minY, cw, ch, 0, 0, tw, th);

	var dataUrl = encodeCanvasSafe(out);
	if (!dataUrl) return { ok: false, reason: 'encode_failed_or_too_large' };

	return { ok: true, dataUrl: dataUrl, width: tw, height: th, nativeTransparent: nativeTransparent };
}

function readBoundedBlob(response, maxBytes) {
	if (!response.body || !response.body.getReader) {
		return response.arrayBuffer().then(function(ab) {
			if (ab.byteLength > maxBytes) throw new Error('thumb_too_large');
			return new Blob([ab], { type: response.headers.get('content-type') || 'image/jpeg' });
		});
	}
	var reader = response.body.getReader();
	var chunks = [];
	var received = 0;
	function pump() {
		return reader.read().then(function(step) {
			if (step.done) {
				return new Blob(chunks, { type: response.headers.get('content-type') || 'image/jpeg' });
			}
			received += step.value.byteLength;
			if (received > maxBytes) {
				try { reader.cancel(); } catch (e) {}
				throw new Error('thumb_too_large');
			}
			chunks.push(step.value);
			return pump();
		});
	}
	return pump();
}

var DEFINITIVE_MISS_CODES = {
	cached_miss: true,
	no_candidates: true,
	no_clean_studio_photo: true,
	foreground_lost: true,
	foreground_eroded: true,
	fragmented_remnant: true,
	extreme_aspect_ratio: true,
	encode_failed_or_too_large: true
};

function isDefinitiveMissCode(code) {
	return !!DEFINITIVE_MISS_CODES[String(code || '')];
}

function loadCandidateThumbnail(url, opts) {
	if (!isAllowedThumbnailUrl(url)) return Promise.reject(new Error('disallowed_url'));
	var isCancelled = (opts && opts.isCancelled) || function() { return false; };
	if (isCancelled()) return Promise.reject(new Error('aborted'));
	var ctrl = (typeof AbortController !== 'undefined') ? new AbortController() : null;
	var timer = setTimeout(function() { if (ctrl) ctrl.abort(); }, 6000);
	var cancelPoll = setInterval(function() {
		if (isCancelled() && ctrl) ctrl.abort();
	}, 250);
	function cleanup() { clearTimeout(timer); clearInterval(cancelPoll); }
	return fetch(url, {
		method: 'GET',
		mode: 'cors',
		credentials: 'omit',
		referrerPolicy: 'no-referrer',
		redirect: 'error',
		cache: 'force-cache',
		signal: ctrl ? ctrl.signal : undefined
	}).then(function(res) {
		if (!res.ok) throw new Error('thumb_http_' + res.status);
		var ct = String(res.headers.get('content-type') || '').toLowerCase();
		if (!/^image\/(jpeg|jpg|png|webp)\b/.test(ct)) throw new Error('thumb_bad_ctype');
		return readBoundedBlob(res, MAX_THUMB_BYTES);
	}).then(function(blob) {
		cleanup();
		if (isCancelled()) throw new Error('aborted');
		return new Promise(function(resolve, reject) {
			var objUrl = URL.createObjectURL(blob);
			var img = new Image();
			img.crossOrigin = 'anonymous';
			img.onload = function() {
				URL.revokeObjectURL(objUrl);
				resolve(img);
			};
			img.onerror = function() {
				URL.revokeObjectURL(objUrl);
				reject(new Error('thumb_decode_error'));
			};
			img.src = objUrl;
		});
	}, function(err) {
		cleanup();
		throw err;
	});
}

function autoDiscoverAndSave(opts) {
	var slug = opts && opts.slug;
	var modelName = sanitizeModelForSearch(opts && opts.model);
	var rpc = (opts && opts.rpc) || {};
	var minScore = (opts && opts.minScore) || 72;
	var serverNeg = opts && opts.serverNeg;
	var force = !!(opts && opts.force);
	var isCancelled = (opts && opts.isCancelled) || function() { return false; };
	var nowFn = (opts && typeof opts.nowFn === 'function') ? opts.nowFn : function() { return Date.now(); };
	var scored = [];
	var bestScore = 0;

	if (!slug || !modelName || !rpc.discoverIcon || !rpc.saveIcon) {
		return Promise.resolve({ ok: false, cutoutOk: false, savedOk: false, retryable: false, reason: 'invalid_args' });
	}
	if (!force && isNegativeCached(slug, serverNeg, nowFn)) {
		return Promise.resolve({ ok: false, cutoutOk: false, savedOk: false, retryable: false, reason: 'negative_cached' });
	}

	function persistNegative(reason) {
		if (!isDefinitiveMissCode(reason)) {
			return Promise.resolve({ ok: false, cutoutOk: false, savedOk: false, retryable: true, reason: reason, bestScore: bestScore });
		}
		return Promise.resolve().then(function() {
			return rpc.saveIcon(slug, modelName, '', true);
		}).then(function(negRes) {
			if (negRes && negRes.success === true) {
				markNegative(slug, nowFn);
				return { ok: false, cutoutOk: false, savedOk: false, retryable: false, reason: reason, bestScore: bestScore };
			}
			var nCode = (negRes && negRes.code) || 'neg_save_failed';
			return { ok: false, cutoutOk: false, savedOk: false, retryable: true, reason: nCode, bestScore: bestScore };
		}).catch(function() {
			return { ok: false, cutoutOk: false, savedOk: false, retryable: true, reason: 'neg_save_rpc_error', bestScore: bestScore };
		});
	}

	return Promise.resolve(rpc.discoverIcon(modelName, force)).then(function(res) {
		if (isCancelled()) return { ok: false, cutoutOk: false, savedOk: false, retryable: true, reason: 'aborted' };
		if (!res || res.success === false) {
			var code = (res && res.code) || 'discover_failed';
			return { ok: false, cutoutOk: false, savedOk: false, retryable: true, reason: code };
		}
		var cands = Array.isArray(res.candidates) ? res.candidates.slice(0, 6) : [];
		if (res.cached_miss || cands.length === 0) {
			markNegative(slug, nowFn);
			return { ok: false, cutoutOk: false, savedOk: false, retryable: false, reason: res.cached_miss ? 'cached_miss' : 'no_candidates' };
		}

		var thumbFetchErrors = 0;
		var chain = Promise.resolve();
		cands.forEach(function(cand) {
			chain = chain.then(function() {
				if (isCancelled()) return;
				var url = cand && cand.url;
				if (!isAllowedThumbnailUrl(url)) return;
				return loadCandidateThumbnail(url, { isCancelled: isCancelled }).then(function(img) {
					if (isCancelled()) return;
					var nw = img.naturalWidth || 0;
					var nh = img.naturalHeight || 0;
					if (!nw || !nh) return;
					var ps = Math.min(1, MAX_PROBE_SIDE / Math.max(nw, nh));
					var pw = Math.max(1, Math.round(nw * ps));
					var ph = Math.max(1, Math.round(nh * ps));
					var probe = document.createElement('canvas');
					probe.width = pw;
					probe.height = ph;
					var pctx = probe.getContext('2d', { willReadFrequently: true });
					pctx.drawImage(img, 0, 0, pw, ph);
					var m = scoreStudioCandidate(pctx.getImageData(0, 0, pw, ph).data, pw, ph);
					if (m.score > bestScore) bestScore = m.score;
					if (m.score >= minScore) {
						scored.push({ img: img, url: url, score: m.score, reason: m.reason });
					}
				}).catch(function() {
					thumbFetchErrors++;
				});
			});
		});

		return chain.then(function() {
			if (isCancelled()) return { ok: false, cutoutOk: false, savedOk: false, retryable: true, reason: 'aborted' };
			scored.sort(function(a, b) { return b.score - a.score; });
			var topCandidates = scored.slice(0, 3);
			if (topCandidates.length === 0) {
				scored.length = 0;
				if (thumbFetchErrors > 0) {
					return { ok: false, cutoutOk: false, savedOk: false, retryable: true, reason: 'thumb_fetch_failed', bestScore: bestScore };
				}
				return persistNegative('no_clean_studio_photo');
			}

			var chosen = null;
			var chosenCut = null;
			var lastCutReason = 'no_clean_studio_photo';
			for (var ti = 0; ti < topCandidates.length; ti++) {
				var cut = floodCutoutAndTrim(topCandidates[ti].img, MAX_OUT_DIM);
				if (cut && cut.ok) {
					chosen = topCandidates[ti];
					chosenCut = cut;
					break;
				}
				lastCutReason = (cut && cut.reason) || lastCutReason;
			}
			// Release temporary image references
			for (var ri = 0; ri < scored.length; ri++) scored[ri].img = null;
			scored.length = 0;
			topCandidates.length = 0;

			if (!chosenCut) {
				if (thumbFetchErrors > 0) {
					return { ok: false, cutoutOk: false, savedOk: false, retryable: true, reason: 'thumb_fetch_failed', bestScore: bestScore };
				}
				return persistNegative(lastCutReason);
			}
			if (isCancelled()) return { ok: false, cutoutOk: true, savedOk: false, retryable: true, reason: 'aborted' };
			return Promise.resolve(rpc.saveIcon(slug, modelName, chosenCut.dataUrl, false)).then(function(saveRes) {
				var savedOk = !!(saveRes && saveRes.success === true);
				if (savedOk) clearNegative(slug);
				var sCode = savedOk ? 'saved' : ((saveRes && saveRes.code) || 'save_failed');
				return {
					ok: savedOk,
					cutoutOk: true,
					savedOk: savedOk,
					retryable: !savedOk,
					id: slug,
					score: chosen.score,
					dataUrl: chosenCut.dataUrl,
					width: chosenCut.width,
					height: chosenCut.height,
					reason: sCode
				};
			}).catch(function() {
				return { ok: false, cutoutOk: true, savedOk: false, retryable: true, id: slug, dataUrl: chosenCut.dataUrl, reason: 'save_rpc_error' };
			});
		});
	}).catch(function() {
		return { ok: false, cutoutOk: false, savedOk: false, retryable: true, reason: 'discover_rpc_error' };
	});
}

return baseclass.extend({
	sanitizeModelForSearch: sanitizeModelForSearch,
	isAllowedThumbnailUrl: isAllowedThumbnailUrl,
	isSafeRasterDataUrl: isSafeRasterDataUrl,
	isNegativeCached: isNegativeCached,
	isDefinitiveMissCode: isDefinitiveMissCode,
	markNegative: markNegative,
	clearNegative: clearNegative,
	scoreStudioCandidate: scoreStudioCandidate,
	floodCutoutAndTrim: floodCutoutAndTrim,
	autoDiscoverAndSave: autoDiscoverAndSave
});
// [/VERIFIED-GOLDEN]
