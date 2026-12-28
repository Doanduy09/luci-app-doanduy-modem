'use strict';
'require baseclass';

return baseclass.extend({
	__init__: function() {
		if (typeof window === 'undefined' || !window.L || !L.env || !Array.isArray(L.env.requestpath))
			return;
		if (L.env.requestpath.join('/') !== 'admin/network/network')
			return;
		if (typeof L.require === 'function')
			L.require('doanduy.net_ifaces_clean').catch(function() {});
	}
});
