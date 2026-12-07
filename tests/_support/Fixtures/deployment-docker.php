#!/usr/bin/env php
<?php

if (($argv[1] ?? '') === 'ps') {
    exit(0);
}
if (str_starts_with($argv[1] ?? '', '-')
    && (in_array('up', $argv, true) || in_array('down', $argv, true))) {
    if (in_array('down', $argv, true)) {
        exit(0);
    }
    file_put_contents('/tmp/deployment-started', 'started');
    fwrite(STDERR, str_repeat("Pulling image...\n", 32768));
    sleep(5);
    exit(0);
}
fwrite(STDERR, "Unexpected command in deployment smoke test.\n");
exit(1);
