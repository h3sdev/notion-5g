(function($){
	// Router > Advanced Settings > Outbound VPN (LAN clients through a Surfshark OpenVPN/WireGuard profile). Talks
	// to /vpncli.cgi (JSON). Profiles are checked by vpncli.sh on the router; the password is write-only.
	$.fn.objVpnOut = function(){
		var url = window.location.protocol + "//" + window.location.host + "/vpncli.cgi";
		var timer = null;
		var MAX = 16384;
		var T = function(k){ return jQuery.i18n.prop(k); };
		var esc = function(s){ return $('<i>').text(s).html(); };
		var certs = {}; // separate files (alternative to a self-contained .ovpn): tag -> PEM

		this.onLoad = function(){
			LoadWebPage("html/router/vpncli.html");
			$('#lt_btnApply').click(save);
			$('#lt_VPNC_btnReconnect').click(function(){ post("action=restart", "status"); });
			$('#lt_VPNC_btnUpload').click(upload);
			$('#vpncFile').change(readFile);
			$('.vpncCert').change(readCert);
			$('#vpncProfiles').on('click', '.vpncDel', function(){
				post("action=delete&name=" + encodeURIComponent($(this).attr('data-name')), "profiles");
			});
			// edit: load the stored profile into the form; saving it under the same name replaces it
			$('#vpncProfiles').on('click', '.vpncEdit', function(){
				request("POST", "action=show&name=" + encodeURIComponent($(this).attr('data-name')), function(ok, d){
					if(!ok){ msg(errText(d && d.error)); return; }
					$('#vpncName').val(d.name); $('#vpncType').val(d.type); $('#vpncContent').val(d.content); $('#vpncFile').val("");
					if($('#vpncContent').length){ $('#vpncContent')[0].scrollIntoView(); $('#vpncContent').focus(); }   // left the page meanwhile
				}, "none");
			});
			request("GET", null, null);
			if(timer){ clearInterval(timer); }
			timer = setInterval(function(){
				if(!$('#vpncEnable').length){ clearInterval(timer); timer = null; return; }
				request("GET", null, null, "status");
			}, 5000);
		};

		function val(id){ return $.trim($(id).val()); }
		function msg(text){ showMsgBox(T("lt_VPNC_title"), text); }

		function save(){
			var u = val('#vpncUser');
			if(u !== "" && !/^[A-Za-z0-9._@-]{1,64}$/.test(u)){ msg(T("lt_VPNC_err_username")); return; }
			post("enabled=" + ($('#vpncEnable').prop('checked') ? 1 : 0)
				+ "&allow_down=" + ($('#vpncAllowDown').prop('checked') ? 1 : 0)
				+ "&active=" + encodeURIComponent($('input[name=vpncActive]:checked').val() || "")
				+ "&username=" + encodeURIComponent(u)
				+ "&password=" + encodeURIComponent(val('#vpncPass')), undefined);
		}

		// Surfshark names its files "co-bog.prod.surfshark.com_udp.ovpn": suggest "co-bog" and the type
		function readFile(){
			var f = this.files && this.files[0];
			if(!f){ return; }
			if(f.size > MAX){ msg(T("lt_VPNC_err_size")); $(this).val(""); return; }
			if(val('#vpncName') === ""){
				$('#vpncName').val(f.name.toLowerCase().split('.')[0].replace(/[^a-z0-9_-]/g, "-").replace(/^[_-]+/, "").substr(0, 24));
			}
			$('#vpncType').val(/\.conf$/i.test(f.name) ? "wg" : "ovpn");
			var r = new FileReader();
			r.onload = function(){ $('#vpncContent').val(r.result); };
			r.readAsText(f);
		}

		// ca.crt / client.crt / client.key / ta.key given apart from the .ovpn: keep only their PEM blocks (a client.crt
		// from easy-rsa starts with a text dump the router refuses)
		function readCert(){
			var input = this, f = this.files && this.files[0], tag = $(this).attr('data-tag');
			delete certs[tag];
			if(!f){ return; }
			if(f.size > MAX){ msg(T("lt_VPNC_err_size")); $(input).val(""); return; }
			var r = new FileReader();
			r.onload = function(){
				var pem = (r.result.replace(/\r/g, "").match(/-----BEGIN [A-Za-z0-9 ]+-----[\s\S]*?-----END [A-Za-z0-9 ]+-----/g) || []).join("\n");
				if(!{ca: /CERTIFICATE/, cert: /CERTIFICATE/, key: /PRIVATE KEY/, ta: /OpenVPN Static key/}[tag].test(pem)){
					msg(T("lt_VPNC_err_certfile") + " (" + f.name + ")"); $(input).val(""); return;
				}
				certs[tag] = pem;
			};
			r.readAsText(f);
		}

		// puts the separate files into the profile as inline blocks, in place of the file references the router
		// refuses ("ca ca.crt", "tls-auth ta.key 1" -> key-direction 1) or of inline blocks already there
		function inlineCerts(c){
			c = c.replace(/\r/g, "");
			var fail = false;
			$.each({ca: "ca", cert: "cert", key: "key", ta: "tls-auth|tls-crypt"}, function(k, d){
				if(!certs[k]){ return; }
				var ref = c.match(new RegExp("^[ \\t]*(" + d + ")[ \\t]+\\S+([ \\t]+([01]))?[ \\t]*$", "m"));
				var blk = c.match(new RegExp("<(" + d + ")>"));
				var tag = ref ? ref[1] : blk ? blk[1] : k;
				if(k == "ta" && !ref && !blk){ fail = true; return false; } // tls-auth or tls-crypt: the profile must say
				if(ref){ c = c.replace(ref[0], ref[3] ? "key-direction " + ref[3] : ""); }
				c = c.replace(new RegExp("<(" + d + ")>[\\s\\S]*?</(" + d + ")>\\n?"), "");
				c = c.replace(/\n*$/, "\n") + "<" + tag + ">\n" + certs[k] + "\n</" + tag + ">\n";
			});
			return fail ? null : c;
		}

		function upload(){
			var name = val('#vpncName'), c = $('#vpncContent').val();
			if(!/^[a-z0-9][a-z0-9_-]{0,23}$/.test(name)){ msg(T("lt_VPNC_err_name")); return; }
			if(!$.isEmptyObject(certs)){
				if($('#vpncType').val() != "ovpn"){ msg(T("lt_VPNC_err_certwg")); return; }
				c = inlineCerts(c);
				if(c === null){ msg(T("lt_VPNC_err_ta")); return; }
				$('#vpncContent').val(c); // what is sent stays visible (and editable if the router refuses it)
			}
			if(c === "" || c.length > MAX){ msg(T("lt_VPNC_err_size")); return; }
			post("action=upload&name=" + name + "&type=" + $('#vpncType').val() + "&content=" + encodeURIComponent(c), "profiles", function(){
				$('#vpncName, #vpncContent, #vpncFile, .vpncCert').val(""); certs = {};
			});
		}

		var KNOWN = ["no_profile", "wg_unsupported", "tun_unsupported", "credentials", "in_use", "not_found", "name",
			"size", "limit", "username", "password", "active"];
		function errText(e){
			if(!e){ return T("lt_fail"); }
			if($.inArray(e, KNOWN) >= 0){ return T("lt_VPNC_err_" + e); }
			if(/[:]|^(line|no_remote|no_ca|wg_peers|wg_allowedips)$/.test(e)){ return T("lt_VPNC_errProfile") + " (" + e + ")"; }
			return T("lt_fail") + " (" + e + ")";
		}

		function post(data, mode, onOk){
			request("POST", data, function(ok, d){
				$('#vpncPass').val("");
				if(ok && onOk){ onOk(); }
				msg(ok ? T("lt_succ") : errText(d && d.error));
			}, mode);
		}

		function fmtBytes(n){
			if(n > 1048576){ return (n / 1048576).toFixed(1) + " MB"; }
			return Math.round(n / 1024) + " KB";
		}

		// mode: undefined = everything; "profiles" = status + table (keeps unsaved form fields); "status" = status only
		function render(d, mode){
			var s = d.status || {};
			var txt = T("lt_VPNC_st_" + (s.state || "off"));
			if(s.state == "connected"){
				txt += " " + s.ip + " · " + T("lt_VPNC_server") + " " + s.server + " · DNS " + (s.dns || "-")
					+ (s.since ? " · " + T("lt_VPNC_since") + " " + s.since : "") + " · ↓" + fmtBytes(s.rx) + " ↑" + fmtBytes(s.tx);
			}
			var color = {connected: "#1a7f37", connecting: "#b35c00", down: "#c00", unsupported: "#c00", noprofile: "#c00"}[s.state] || "";
			$('#vpncState').text(txt).css({color: color, fontWeight: color ? "bold" : ""});
			var warn = s.lan == "blocked" ? T("lt_VPNC_lanBlocked") : (s.state == "connected" && !s.dns) ? T("lt_VPNC_noDns") : "";
			// not connected: the last error of the log under the status, so the cause is seen without reading the log
			if(s.state && s.state != "connected" && s.state != "off"){
				var e = $.grep(s.log || [], function(l){ return /error|fail|cannot|refused|AUTH_FAILED|did not start|no handshake/i.test(l); }).pop();
				if(e){ warn += (warn ? " " : "") + T("lt_VPNC_lastError") + " " + e; }
			}
			$('#vpncWarn').text(warn);
			$('#lt_VPNC_wgMissing').toggle(!d.wg_supported);
			// follow the end of the log unless the user scrolled up to read
			var lg = $('#vpncLog')[0];
			if(!lg){ return; }   // left the page while this request was in flight
			var atEnd = lg.scrollHeight - lg.scrollTop - lg.clientHeight < 20;
			$('#vpncLog').text((s.log || []).join("\n"));
			if(atEnd){ lg.scrollTop = lg.scrollHeight; }
			if(mode == "status"){ return; }
			var cur = mode ? $('input[name=vpncActive]:checked').val() : d.active;
			var rows = "";
			$.each(d.profiles || [], function(i, p){
				rows += "<tr><td><input type='radio' name='vpncActive' value='" + esc(p.name) + "'" + (p.name == cur ? " checked" : "")
					+ "></td><td>" + esc(p.name) + "</td><td>" + (p.type == "wg" ? "WireGuard" : "OpenVPN")
					+ (p.type == "wg" && !d.wg_supported ? " (" + T("lt_VPNC_notAvailable") + ")" : "")
					+ "</td><td style='word-break:break-all'>" + esc(p.server) + "</td><td style='white-space:nowrap'><input type='button' class='btn-apply vpncEdit' data-name='"
					+ esc(p.name) + "' value='" + esc(T("lt_VPNC_edit")) + "'> <input type='button' class='btn-apply vpncDel' data-name='"
					+ esc(p.name) + "' value='" + esc(T("lt_VPNC_delete")) + "'></td></tr>";
			});
			$('#vpncProfiles').html(rows || "<tr><td colspan='5'>" + esc(T("lt_VPNC_noProfiles")) + "</td></tr>");
			if(mode){ return; }
			$('#vpncEnable').prop('checked', d.enabled == 1);
			$('#vpncAllowDown').prop('checked', d.allow_down == 1);
			$('#vpncUser').val(d.username);
			$('#vpncPass').attr('placeholder', d.password_set ? T("lt_VPNC_saved") : "");
		}

		function request(method, data, done, mode){
			$.ajax({
				type: method, url: url, data: data,
				contentType: "application/x-www-form-urlencoded", dataType: "json", cache: false,
				timeout: 60000, headers: { "X-Requested-With": "XMLHttpRequest" },
				success: function(d){
					if(d && d.result == "ok" && mode != "none"){ render(d, mode); }
					if(done){ done(d && d.result == "ok", d); }
				},
				error: function(xhr){
					if(xhr.status == 401){ clearAuthheader(); return; }
					var d = null; try { d = JSON.parse(xhr.responseText); } catch(e){}
					if(done){ done(false, d); }
				}
			});
		}
		return this;
	};
})(jQuery);
