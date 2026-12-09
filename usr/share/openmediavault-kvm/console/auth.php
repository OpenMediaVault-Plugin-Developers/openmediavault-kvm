<?php
/**
 * @license   http://www.gnu.org/licenses/gpl.html GPL Version 3
 * @author    OpenMediaVault Plugin Developers <plugins@omv-extras.org>
 * @copyright Copyright (c) 2026 openmediavault plugin developers
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <http://www.gnu.org/licenses/>.
 *
 * nginx auth_request endpoint for the KVM web consoles and the monitor
 * dashboard. Answers 204 when the request carries the session of a logged-in
 * openmediavault administrator, 401 otherwise.
 *
 * The session is opened read-only (read_and_close): this check never takes
 * the session lock, never writes the session and never extends it, so a
 * console left open does not keep the web UI session alive.
 */

function deny()
{
    http_response_code(401);
    exit(0);
}

try {
    require_once("openmediavault/autoloader.inc");
    require_once("openmediavault/env.inc");
    require_once("openmediavault/functions.inc");
    require_once("openmediavault/globals.inc");

    // No session cookie: do not let session_start() create one.
    if (!isset($_COOKIE[session_name()]) ||
        !is_string($_COOKIE[session_name()]) ||
        $_COOKIE[session_name()] === "") {
        deny();
    }
    if (false === session_start(['read_and_close' => true])) {
        deny();
    }

    $session = &\OMV\Session::getInstance();
    // Same checks as \OMV\Session::validate(), without destroying the
    // session on failure, plus the administrator role.
    if (!$session->isAuthenticated()) {
        deny();
    }
    if (!(intval($session->getRole()) & OMV_ROLE_ADMINISTRATOR)) {
        deny();
    }
    $userAgent = array_value($_SERVER, "HTTP_USER_AGENT");
    if (!is_null($userAgent) &&
        array_value($_SESSION, "useragent") !== $userAgent) {
        deny();
    }
    if ($session->isTimeout()) {
        deny();
    }
    $username = $session->getUsername();
    if (!is_string($username) || (false === posix_getpwnam($username))) {
        deny();
    }

    http_response_code(204);
} catch (\Throwable $e) {
    deny();
}
