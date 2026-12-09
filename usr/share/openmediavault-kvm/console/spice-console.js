/*
   Copyright (C) 2012 by Jeremy P. White <jwhite@codeweavers.com>

   This file is part of spice-html5.

   spice-html5 is free software: you can redistribute it and/or modify
   it under the terms of the GNU Lesser General Public License as published by
   the Free Software Foundation, either version 3 of the License, or
   (at your option) any later version.

   spice-html5 is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   You should have received a copy of the GNU Lesser General Public License
   along with spice-html5.  If not, see <http://www.gnu.org/licenses/>.

   openmediavault-kvm: the scripts of spice_auto.html (Debian spice-html5),
   moved out of the page. See spice.html for the list of changes.
*/

import * as SpiceHtml5 from './main.js';

var sc;
var params = new URLSearchParams(window.location.search);

function spice_error(e)
{
    disconnect();
    if (e !== undefined && e.message === "Permission denied.") {
        var pass = prompt("Password");
        connect(pass);
    }
}

function connect(password)
{
    // The console websocket is always proxied by the web server that served
    // this page. The URL only selects the console, by its token.
    var scheme = (window.location.protocol == 'https:') ? "wss://" : "ws://";
    var token = params.get('token') || '';
    var uri = scheme + window.location.host +
        '/kvm-console/websockify?token=' + encodeURIComponent(token);

    if (password === undefined) {
        password = '';
    }

    if (sc) {
        sc.stop();
    }

    try
    {
        sc = new SpiceHtml5.SpiceMainConn({uri: uri, screen_id: "spice-screen", dump_id: "debug-div",
                    message_id: "message-div", password: password, onerror: spice_error, onagent: agent_connected });
    }
    catch (e)
    {
        alert(e.toString());
        disconnect();
    }
}

function disconnect()
{
    console.log(">> disconnect");
    if (sc) {
        sc.stop();
    }
    if (window.File && window.FileReader && window.FileList && window.Blob)
    {
        var spice_xfer_area = document.getElementById('spice-xfer-area');
        if (spice_xfer_area != null) {
            document.getElementById('spice-area').removeChild(spice_xfer_area);
        }
        document.getElementById('spice-area').removeEventListener('dragover', SpiceHtml5.handle_file_dragover, false);
        document.getElementById('spice-area').removeEventListener('drop', SpiceHtml5.handle_file_drop, false);
    }
    console.log("<< disconnect");
}

function agent_connected(sc)
{
    window.addEventListener('resize', SpiceHtml5.handle_resize);
    window.spice_connection = this;

    SpiceHtml5.resize_helper(this);

    if (window.File && window.FileReader && window.FileList && window.Blob)
    {
        var spice_xfer_area = document.createElement("div");
        spice_xfer_area.setAttribute('id', 'spice-xfer-area');
        document.getElementById('spice-area').appendChild(spice_xfer_area);
        document.getElementById('spice-area').addEventListener('dragover', SpiceHtml5.handle_file_dragover, false);
        document.getElementById('spice-area').addEventListener('drop', SpiceHtml5.handle_file_drop, false);
    }
    else
    {
        console.log("File API is not supported");
    }
}

function show_debug_logs()
{
    var content = document.getElementById('message-div');
    if (content.style.display === 'block') {
        content.style.display = 'none';
    } else {
        content.style.display = 'block';
    }
}

function display_hostname()
{
    // textContent, never innerHTML: the title comes from the URL.
    var name = params.get('title');
    if (name) {
        document.getElementById('hostname').textContent = name;
        document.title = name;
    }
}

function open_nav()
{
    document.getElementById('Sidenav').className = 'SidenavOpen';
}

function close_nav()
{
    document.getElementById('Sidenav').className = 'SidenavClosed';
}

document.getElementById('openNav').addEventListener('click', open_nav);
document.getElementById('closeNav').addEventListener('click', close_nav);
document.getElementById('debugLogs').addEventListener('click', show_debug_logs);
document.getElementById('sendCtrlAltDel').addEventListener('click', function() { SpiceHtml5.sendCtrlAltDel(sc); });
display_hostname();
connect(undefined);
