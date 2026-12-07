<?php

namespace App\Libraries;

/**
 * Runtime compatibility checks for catalog entries.
 *
 * Probes are persisted in writable/compatibility.json so every PHP worker
 * sees the same result. The host is assumed not to change while that cache
 * file exists.
 */
final class Compatibility
{
    private const CACHE_VERSION = 1;
    private const CACHE_FILE = 'compatibility.json';

    /**
     * @param array{platform: array<string, bool>, docker_required: bool} $compatibility
     */
    public static function supports(
        array $compatibility,
        ?string $platform = null,
        ?bool $dockerAvailable = null,
    ): bool {
        $platforms = $compatibility['platform'] ?? [];
        if (is_array($platforms)) {
            $currentPlatform = self::normalizePlatform($platform ?? self::currentPlatform());
            foreach ($platforms as $name => $supported) {
                if (self::normalizePlatform((string) $name) === $currentPlatform && $supported === false) {
                    return false;
                }
            }
        }

        if (($compatibility['docker_required'] ?? false) === true) {
            $available = $dockerAvailable ?? self::dockerAvailable();
            if (! $available) {
                return false;
            }
        }

        return true;
    }

    public static function currentPlatform(): string
    {
        $cache = self::readCache();
        if (isset($cache['platform']) && is_string($cache['platform']) && $cache['platform'] !== '') {
            return self::normalizePlatform($cache['platform']);
        }

        $platform = self::normalizePlatform(self::detectPlatform());
        $cache['platform'] = $platform;
        self::writeCache($cache);

        return $platform;
    }

    public static function normalizePlatform(string $platform): string
    {
        $platform = strtolower(trim($platform));

        return match ($platform) {
            'aarch64', 'arm64', 'armv8' => 'arm64',
            'x86_64', 'amd64', 'amm64' => 'amd64',
            'armv8l', 'armv7l', 'armv7' => 'armv7',
            'armv6l', 'armv6' => 'armv6',
            'i686', 'i386', 'x86' => 'x86',
            default => $platform,
        };
    }

    public static function dockerAvailable(): bool
    {
        $cache = self::readCache();
        if (array_key_exists('docker_available', $cache) && is_bool($cache['docker_available'])) {
            return $cache['docker_available'];
        }

        $available = self::detectDocker();
        $cache['docker_available'] = $available;
        self::writeCache($cache);

        return $available;
    }

    /**
     * Remove the cached probes. Intended for tests.
     */
    public static function reset(): void
    {
        $file = self::cacheFile();
        if ($file !== null) {
            @unlink($file);
            clearstatcache(true, $file);
        }
    }

    private static function detectPlatform(): string
    {
        $machine = php_uname('m');

        return is_string($machine) && trim($machine) !== '' ? $machine : 'unknown';
    }

    private static function detectDocker(): bool
    {
        $backend = getenv('COMPOSE_OVERLAY_COMPOSE');
        if (is_string($backend) && strtolower(trim($backend)) === 'udocker') {
            return false;
        }

        $host = getenv('DOCKER_HOST');
        if (is_string($host) && trim($host) !== '') {
            $host = trim($host);
            if (str_starts_with($host, 'unix://')) {
                return file_exists(substr($host, 7));
            }
            if (str_starts_with($host, 'tcp://')
                || str_starts_with($host, 'http://')
                || str_starts_with($host, 'https://')
                || str_starts_with($host, 'ssh://')) {
                return true;
            }

            return false;
        }

        $context = getenv('DOCKER_CONTEXT');
        if (is_string($context) && trim($context) !== '' && strtolower(trim($context)) !== 'default') {
            return true;
        }

        return file_exists('/var/run/docker.sock');
    }

    /**
     * @return array<string, mixed>
     */
    private static function readCache(): array
    {
        $file = self::cacheFile();
        if ($file === null) {
            return [];
        }
        clearstatcache(true, $file);
        if (! is_file($file)) {
            return [];
        }

        $contents = @file_get_contents($file);
        if (! is_string($contents)) {
            return [];
        }

        try {
            $cache = json_decode($contents, true, 512, JSON_THROW_ON_ERROR);
        } catch (\JsonException) {
            return [];
        }

        if (! is_array($cache) || ($cache['version'] ?? null) !== self::CACHE_VERSION) {
            return [];
        }

        return $cache;
    }

    /**
     * @param array<string, mixed> $cache
     */
    private static function writeCache(array $cache): void
    {
        $file = self::cacheFile();
        if ($file === null) {
            return;
        }

        $directory = dirname($file);
        if (! is_dir($directory) && ! @mkdir($directory, 0755, true) && ! is_dir($directory)) {
            return;
        }

        $cache['version'] = self::CACHE_VERSION;
        $contents = json_encode($cache, JSON_UNESCAPED_SLASHES);
        if (! is_string($contents)) {
            return;
        }

        $temporary = @tempnam($directory, 'compatibility-');
        if ($temporary === false) {
            return;
        }

        try {
            if (@file_put_contents($temporary, $contents . "\n") !== strlen($contents) + 1) {
                return;
            }
            @chmod($temporary, 0644);
            @rename($temporary, $file);
            clearstatcache(true, $file);
        } finally {
            if (is_file($temporary)) {
                @unlink($temporary);
            }
        }
    }

    private static function cacheFile(): ?string
    {
        if (! defined('WRITEPATH')) {
            return null;
        }

        return rtrim(WRITEPATH, DIRECTORY_SEPARATOR) . DIRECTORY_SEPARATOR . self::CACHE_FILE;
    }
}
