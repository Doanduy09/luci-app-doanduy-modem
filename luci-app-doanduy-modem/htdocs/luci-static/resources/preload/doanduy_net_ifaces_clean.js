'use strict';
'require baseclass';

(function() {
	var STYLE_ID = 'dd-hide-nopasswd-css';
	var SHOW_CLS = 'dd-show-nopasswd';
	var HIDE_CLS = 'dd-nopasswd-alert-hidden';
	// Two separate rules so legacy browsers without :has() still parse Rule 1 cleanly.
	var RULE_FALLBACK = 'html:not(.dd-show-nopasswd) .dd-nopasswd-alert-hidden{display:none !important;}';
	var RULE_HAS =
		'html:not(.dd-show-nopasswd) #maincontent > .alert-message:not(.modal):not(.fade-in):not([role="dialog"]):not(:is(#view,noscript,.modal,.cbi-modal,[role="dialog"]) *):has(> .right > a.btn[href$="/admin/system/admin"]):not(:has(form,input,select,textarea,a:not([href$="/admin/system/admin"]))' +
		'),html:not(.dd-show-nopasswd) #maincontent > .container > .alert-message:not(.modal):not(.fade-in):not([role="dialog"]):not(:is(#view,noscript,.modal,.cbi-modal,[role="dialog"]) *):has(> .right > a.btn[href$="/admin/system/admin"]):not(:has(form,input,select,textarea,a:not([href$="/admin/system/admin"]))' +
		'),html:not(.dd-show-nopasswd) header > .fill > .container > .alert-message:not(.modal):not(.fade-in):not([role="dialog"]):not(:is(#view,noscript,.modal,.cbi-modal,[role="dialog"]) *):has(> .right > a.btn[href$="/admin/system/admin"]):not(:has(form,input,select,textarea,a:not([href$="/admin/system/admin"]))){display:none !important;}';
	var EXACT_HEADINGS = {
		'no password set!': true,
		'chưa được cài đặt mật khẩu!': true,
		'chưa đặt mật khẩu!': true,
		'未设置密码！': true,
		'未设置密码!': true,
		'尚未設定密碼！': true,
		'尚未設定密碼!': true,
		'kein passwort gesetzt!': true,
		'aucun mot de passe défini !': true,
		'aucun mot de passe défini!': true,
		'¡contraseña no establecida!': true,
		'пароль не установлен!': true
	};
	var listenersBound = false;

	function wantShowNoPasswd() {
		try {
			if (typeof window !== 'undefined' && window.location && typeof window.location.search === 'string')
				return /(?:^|[?&])show_nopasswd=1(?:&|$)/.test(window.location.search);
		} catch (e) {}
		return false;
	}

	function isExactSysAdminHref(href) {
		if (!href)
			return false;
		var s = String(href).trim();
		if (!s)
			return false;
		var q = s.indexOf('?');
		if (q >= 0) s = s.slice(0, q);
		var h = s.indexOf('#');
		if (h >= 0) s = s.slice(0, h);
		s = s.replace(/\/+$/, '');
		return (s === 'admin/system/admin' || s.slice(-19) === '/admin/system/admin');
	}

	function directChildrenByClass(parent, cls) {
		var out = [];
		if (!parent || !parent.children)
			return out;
		for (var i = 0; i < parent.children.length; i++) {
			var ch = parent.children[i];
			if (ch && ch.classList && ch.classList.contains(cls))
				out.push(ch);
		}
		return out;
	}

	function collectCandidateAlerts() {
		var roots = [];
		var seen = [];
		function pushRoot(el) {
			if (!el)
				return;
			for (var i = 0; i < seen.length; i++) {
				if (seen[i] === el)
					return;
			}
			seen.push(el);
			roots.push(el);
		}
		var mc = document.getElementById('maincontent');
		if (mc) {
			pushRoot(mc);
			var mcKids = directChildrenByClass(mc, 'container');
			for (var j = 0; j < mcKids.length; j++)
				pushRoot(mcKids[j]);
		}
		if (typeof document.querySelectorAll === 'function') {
			var hContainers = document.querySelectorAll('header > .fill > .container');
			for (var k = 0; k < hContainers.length; k++)
				pushRoot(hContainers[k]);
		}
		var alerts = [];
		for (var r = 0; r < roots.length; r++) {
			var found = directChildrenByClass(roots[r], 'alert-message');
			for (var a = 0; a < found.length; a++)
				alerts.push(found[a]);
		}
		return alerts;
	}

	function hasDirectSysAdminButton(el) {
		var rights = directChildrenByClass(el, 'right');
		for (var i = 0; i < rights.length; i++) {
			var rKids = rights[i].children || [];
			for (var j = 0; j < rKids.length; j++) {
				var btn = rKids[j];
				if (btn && String(btn.tagName || '').toUpperCase() === 'A' &&
				    btn.classList && btn.classList.contains('btn') &&
				    isExactSysAdminHref(btn.getAttribute && btn.getAttribute('href'))) {
					return true;
				}
			}
		}
		return false;
	}

	function hasExactNoPasswdHeading(el) {
		var kids = el.children || [];
		for (var i = 0; i < kids.length; i++) {
			var ch = kids[i];
			if (ch && String(ch.tagName || '').toUpperCase() === 'H4') {
				var txt = String(ch.textContent || '').trim().replace(/\s+/g, ' ').toLowerCase();
				if (EXACT_HEADINGS[txt])
					return true;
			}
		}
		return false;
	}

	function isNoPasswdAlert(el) {
		if (!el || !el.classList)
			return false;
		if (el.classList.contains('modal') || el.classList.contains('fade-in'))
			return false;
		if (typeof el.getAttribute === 'function' && el.getAttribute('role') === 'dialog')
			return false;
		if (typeof el.closest === 'function' && el.closest('#view, noscript, .modal, .cbi-modal, [role="dialog"]'))
			return false;
		if (typeof el.querySelector === 'function' && el.querySelector('form, input, select, textarea'))
			return false;

		var links = (typeof el.querySelectorAll === 'function') ? el.querySelectorAll('a') : [];
		if (links && links.length > 0) {
			for (var i = 0; i < links.length; i++) {
				var href = (links[i] && typeof links[i].getAttribute === 'function') ? links[i].getAttribute('href') : '';
				if (!isExactSysAdminHref(href))
					return false;
			}
			return hasDirectSysAdminButton(el);
		}
		return hasExactNoPasswdHeading(el);
	}

	function classifyNoPasswdAlerts() {
		if (typeof document === 'undefined' || !document.documentElement)
			return;
		var alerts = collectCandidateAlerts();
		for (var i = 0; i < alerts.length; i++) {
			var el = alerts[i];
			if (isNoPasswdAlert(el)) {
				el.classList.add(HIDE_CLS);
			}
		}
	}

	function installNoPasswdGuard() {
		if (typeof document === 'undefined' || !document.documentElement)
			return;
		// Apply ?show_nopasswd=1 override FIRST before checking existing <style id="dd-hide-nopasswd-css">
		var show = wantShowNoPasswd();
		if (document.documentElement.classList) {
			if (show)
				document.documentElement.classList.add(SHOW_CLS);
			else
				document.documentElement.classList.remove(SHOW_CLS);
		}
		if (typeof document.getElementById === 'function' && !document.getElementById(STYLE_ID)) {
			var host = document.head || document.documentElement;
			if (host && typeof document.createElement === 'function' && typeof host.appendChild === 'function') {
				var st = document.createElement('style');
				st.id = STYLE_ID;
				st.textContent = RULE_FALLBACK + RULE_HAS;
				host.appendChild(st);
			}
		}
		classifyNoPasswdAlerts();
		if (!listenersBound && typeof document.addEventListener === 'function') {
			listenersBound = true;
			if (document.readyState === 'loading') {
				document.addEventListener('DOMContentLoaded', classifyNoPasswdAlerts);
			}
			document.addEventListener('luci-loaded', classifyNoPasswdAlerts);
		}
	}

	if (typeof window !== 'undefined')
		window.__ddInstallNoPasswdGuard = installNoPasswdGuard;

	installNoPasswdGuard();
})();

return baseclass.extend({
	__init__: function() {
		if (typeof window !== 'undefined' && typeof window.__ddInstallNoPasswdGuard === 'function')
			window.__ddInstallNoPasswdGuard();
		if (typeof window === 'undefined' || !window.L || !L.env || !Array.isArray(L.env.requestpath))
			return;
		if (L.env.requestpath.join('/') !== 'admin/network/network')
			return;
		if (typeof L.require === 'function')
			L.require('doanduy.net_ifaces_clean').catch(function() {});
	}
});
