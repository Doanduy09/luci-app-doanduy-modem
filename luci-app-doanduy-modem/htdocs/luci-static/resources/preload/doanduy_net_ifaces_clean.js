'use strict';
'require baseclass';

(function() {
	var STYLE_ID = 'dd-hide-nopasswd-css';
	var SHOW_CLS = 'dd-show-nopasswd';
	var SHOW_TOP_CLS = 'dd-show-topchrome';
	var HIDE_CLS = 'dd-nopasswd-alert-hidden';
	// Separate rules so legacy browsers without :has() still parse Rule 1 and top-chrome rules cleanly.
	var RULE_FALLBACK = 'html:not(.dd-show-nopasswd) .dd-nopasswd-alert-hidden{display:none !important;}';
	var RULE_HAS =
		'html:not(.dd-show-nopasswd) #maincontent > .alert-message:not(.modal):not(.fade-in):not([role="dialog"]):not(:is(#view,noscript,.modal,.cbi-modal,[role="dialog"]) *):has(> .right > a.btn[href$="/admin/system/admin"]):not(:has(form,input,select,textarea,a:not([href$="/admin/system/admin"]))' +
		'),html:not(.dd-show-nopasswd) #maincontent > .container > .alert-message:not(.modal):not(.fade-in):not([role="dialog"]):not(:is(#view,noscript,.modal,.cbi-modal,[role="dialog"]) *):has(> .right > a.btn[href$="/admin/system/admin"]):not(:has(form,input,select,textarea,a:not([href$="/admin/system/admin"]))' +
		'),html:not(.dd-show-nopasswd) header > .fill > .container > .alert-message:not(.modal):not(.fade-in):not([role="dialog"]):not(:is(#view,noscript,.modal,.cbi-modal,[role="dialog"]) *):has(> .right > a.btn[href$="/admin/system/admin"]):not(:has(form,input,select,textarea,a:not([href$="/admin/system/admin"]))){display:none !important;}';
	var RULE_TOPCHROME =
		'html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary{background:transparent !important;background-color:transparent !important;box-shadow:none !important;border:0 !important;}' +
		'html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary::after,html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary #argon-appearance{display:none !important;content:none !important;}' +
		'html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > #maincontent{margin-top:0 !important;}' +
		'@media screen and (min-width:769px){' +
		'html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .fill{padding:0.25rem 0 0 !important;}' +
		'html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .fill > .container{min-height:0 !important;}' +
		'html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary #indicators > [data-indicator="poll-status"],html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary #xhr_poll_status{display:none !important;}' +
		'html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > #maincontent > .container{padding-top:0.75rem !important;}' +
		'@supports selector(:has(*)){' +
		'html:not(.dd-show-topchrome):not(.dd-show-nopasswd) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary:not(:has(#indicators > :not([data-indicator="poll-status"]),.pull-right > :not(#xhr_poll_status),.fill > .container > .alert-message:not(.dd-nopasswd-alert-hidden))){display:none !important;}' +
		'html.dd-show-nopasswd:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary:not(:has(#indicators > :not([data-indicator="poll-status"]),.pull-right > :not(#xhr_poll_status),.fill > .container > .alert-message)){display:none !important;}' +
		'}' +
		'}' +
		'@media screen and (max-width:768px){' +
		'html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .fill{padding:0.4rem 0 !important;}' +
		'html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary,html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .showSide,html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .brand,html:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary #indicators span[data-style="inactive"]{color:var(--text-strong,#1e293b) !important;}' +
		'html[data-argon-mode="dark"]:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary,html[data-argon-mode="dark"]:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .showSide,html[data-argon-mode="dark"]:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .brand,html[data-argon-mode="dark"]:not(.dd-show-topchrome) body:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary #indicators span[data-style="inactive"],html:not(.dd-show-topchrome) body.dark:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary,html:not(.dd-show-topchrome) body.dark:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .showSide,html:not(.dd-show-topchrome) body.dark:not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .brand{color:var(--text-strong,#e2e8f0) !important;}' +
		'}' +
		'@media screen and (max-width:768px) and (prefers-color-scheme:dark){' +
		'html:not([data-argon-mode="light"]):not(.dd-show-topchrome) body:not(.light):not(.node-main-login) .main > .main-left + .main-right > header.bg-primary,html:not([data-argon-mode="light"]):not(.dd-show-topchrome) body:not(.light):not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .showSide,html:not([data-argon-mode="light"]):not(.dd-show-topchrome) body:not(.light):not(.node-main-login) .main > .main-left + .main-right > header.bg-primary .brand,html:not([data-argon-mode="light"]):not(.dd-show-topchrome) body:not(.light):not(.node-main-login) .main > .main-left + .main-right > header.bg-primary #indicators span[data-style="inactive"]{color:var(--text-strong,#e2e8f0) !important;}' +
		'}';
	var FULL_CSS = RULE_FALLBACK + RULE_HAS + RULE_TOPCHROME;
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

	function wantShowTopChrome() {
		try {
			if (typeof window !== 'undefined' && window.location && typeof window.location.search === 'string')
				return /(?:^|[?&])show_(?:header|topchrome)=1(?:&|$)/.test(window.location.search);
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
		// Apply independent URL overrides FIRST before checking/updating <style id="dd-hide-nopasswd-css">
		var show = wantShowNoPasswd();
		var showTop = wantShowTopChrome();
		if (document.documentElement.classList) {
			if (show)
				document.documentElement.classList.add(SHOW_CLS);
			else
				document.documentElement.classList.remove(SHOW_CLS);
			if (showTop)
				document.documentElement.classList.add(SHOW_TOP_CLS);
			else
				document.documentElement.classList.remove(SHOW_TOP_CLS);
		}
		if (typeof document.getElementById === 'function') {
			var existing = document.getElementById(STYLE_ID);
			if (!existing) {
				var host = document.head || document.documentElement;
				if (host && typeof document.createElement === 'function' && typeof host.appendChild === 'function') {
					var st = document.createElement('style');
					st.id = STYLE_ID;
					st.textContent = FULL_CSS;
					host.appendChild(st);
				}
			} else if (existing.textContent !== FULL_CSS) {
				existing.textContent = FULL_CSS;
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
