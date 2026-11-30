<?php

declare(strict_types=1);

if ($argc < 3) {
    fwrite(STDERR, "usage: redirect_server.php <port-file> <hits-file> [target-port]\n");
    exit(2);
}

$portFile = $argv[1];
$hitsFile = $argv[2];
$targetPort = $argv[3] ?? null;

$server = stream_socket_server('tcp://127.0.0.1:0', $errno, $errstr);
if ($server === false) {
    fwrite(STDERR, "bind failed: {$errstr}\n");
    exit(1);
}

$name = (string) stream_socket_get_name($server, false);
$port = (int) substr($name, (int) strrpos($name, ':') + 1);
file_put_contents($portFile, (string) $port);

$deadline = time() + 30;
while (time() < $deadline) {
    $connection = @stream_socket_accept($server, 1);
    if ($connection === false) {
        continue;
    }
    stream_set_timeout($connection, 2);
    $request = '';
    while (!feof($connection)) {
        $chunk = fread($connection, 8192);
        if ($chunk === false || $chunk === '') {
            break;
        }
        $request .= $chunk;
        if (strpos($request, "\r\n\r\n") !== false) {
            break;
        }
        if (strlen($request) > 65536) {
            break;
        }
    }
    $split = strpos($request, "\r\n\r\n");
    if ($split !== false && preg_match('/\r\nContent-Length:\s*(\d+)/i', $request, $match) === 1) {
        $needed = (int) $match[1];
        $read = strlen($request) - ($split + 4);
        while ($read < $needed && !feof($connection)) {
            $chunk = fread($connection, 8192);
            if ($chunk === false || $chunk === '') {
                break;
            }
            $read += strlen($chunk);
        }
    }
    if ($targetPort === null) {
        file_put_contents($hitsFile, 'x', FILE_APPEND);
        fwrite(
            $connection,
            "HTTP/1.1 202 Accepted\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok"
        );
    } else {
        fwrite(
            $connection,
            "HTTP/1.1 307 Temporary Redirect\r\n"
            . "Location: http://127.0.0.1:{$targetPort}/capture\r\n"
            . "Content-Length: 0\r\nConnection: close\r\n\r\n"
        );
    }
    fclose($connection);
}

fclose($server);
