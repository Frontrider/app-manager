<?php

use App\Libraries\Catalog;
use App\Libraries\Compatibility;
use CodeIgniter\Test\CIUnitTestCase;

final class CompatibilityTest extends CIUnitTestCase
{
    private string $directory;
    private array $environment = [];

    protected function setUp(): void
    {
        parent::setUp();
        Compatibility::reset();
        $this->directory = sys_get_temp_dir() . '/compatibility-' . bin2hex(random_bytes(8));
        mkdir($this->directory);
        $this->environment = [];
        foreach (['APPS_DIR', 'COMPOSE_OVERLAY_COMPOSE'] as $name) {
            $this->environment[$name] = getenv($name);
            putenv($name);
        }
        putenv('APPS_DIR=' . $this->directory);
        putenv('COMPOSE_OVERLAY_COMPOSE=udocker');
    }

    protected function tearDown(): void
    {
        Compatibility::reset();
        foreach ($this->environment as $name => $value) {
            putenv($value === false ? $name : $name . '=' . $value);
        }

        $files = new RecursiveIteratorIterator(
            new RecursiveDirectoryIterator($this->directory, FilesystemIterator::SKIP_DOTS),
            RecursiveIteratorIterator::CHILD_FIRST,
        );
        foreach ($files as $file) {
            $file->isDir() ? rmdir($file->getPathname()) : unlink($file->getPathname());
        }
        rmdir($this->directory);

        parent::tearDown();
    }

    private function app(string $path, array $metadata = []): string
    {
        $directory = $this->directory . '/' . $path;
        mkdir($directory, 0777, true);
        file_put_contents($directory . '/compose.yaml', "services: {}\n");
        file_put_contents($directory . '/metadata.json', json_encode($metadata, JSON_THROW_ON_ERROR));

        return hash('sha256', $path . '/compose.yaml');
    }

    public function testRuntimeChecksArePersistedToAFile(): void
    {
        $file = rtrim(WRITEPATH, DIRECTORY_SEPARATOR) . DIRECTORY_SEPARATOR . 'compatibility.json';
        $this->assertFileDoesNotExist($file);

        $platform = Compatibility::currentPlatform();
        $this->assertFileExists($file);
        $cache = json_decode(file_get_contents($file), true, 512, JSON_THROW_ON_ERROR);
        $this->assertSame(1, $cache['version']);
        $this->assertSame($platform, $cache['platform']);

        $this->assertFalse(Compatibility::dockerAvailable());
        $cache = json_decode(file_get_contents($file), true, 512, JSON_THROW_ON_ERROR);
        $this->assertFalse($cache['docker_available']);
        $this->assertSame($platform, $cache['platform']);
    }

    public function testPlatformNamesAreNormalized(): void
    {
        $this->assertSame('arm64', Compatibility::normalizePlatform('aarch64'));
        $this->assertSame('arm64', Compatibility::normalizePlatform('ARM64'));
        $this->assertSame('amd64', Compatibility::normalizePlatform('x86_64'));
        $this->assertSame('amd64', Compatibility::normalizePlatform('amm64'));
        $this->assertSame('armv7', Compatibility::normalizePlatform('armv7l'));
    }

    public function testMissingCompatibilityEntriesAreCompatible(): void
    {
        $this->assertTrue(Compatibility::supports([], 'arm64', false));
        $this->assertTrue(Compatibility::supports(['platform' => []], 'arm64', false));
    }

    public function testUnsupportedPlatformIsRejected(): void
    {
        $compatibility = [
            'platform' => ['arm64' => false, 'amd64' => true],
            'docker_required' => false,
        ];

        $this->assertFalse(Compatibility::supports($compatibility, 'arm64', true));
        $this->assertTrue(Compatibility::supports($compatibility, 'amd64', true));
    }

    public function testDockerIsOnlyCheckedWhenRequired(): void
    {
        $this->assertTrue(Compatibility::supports(['docker_required' => false], 'arm64', false));
        $this->assertTrue(Compatibility::supports([], 'arm64', false));
        $this->assertFalse(Compatibility::supports(['docker_required' => true], 'arm64', false));
        $this->assertTrue(Compatibility::supports(['docker_required' => true], 'arm64', true));
    }

    public function testCatalogHidesIncompatibleAppsAndKeepsThemForManagement(): void
    {
        $platform = Compatibility::currentPlatform();
        $hidden = $this->app('hidden/app', [
            'compatibility' => ['platform' => [$platform => false]],
        ]);
        $visible = $this->app('visible/app', [
            'compatibility' => ['platform' => [$platform => true]],
        ]);
        $missing = $this->app('missing/app');
        $docker = $this->app('docker/app', [
            'compatibility' => ['docker_required' => true],
        ]);

        $catalog = new Catalog();
        $visibleIds = array_column($catalog->catalog(), 'id');
        $this->assertContains($visible, $visibleIds);
        $this->assertContains($missing, $visibleIds);
        $this->assertNotContains($hidden, $visibleIds);
        $this->assertNotContains($docker, $visibleIds);

        $allIds = array_column($catalog->catalog(false), 'id');
        $this->assertContains($hidden, $allIds);
        $this->assertContains($docker, $allIds);

        $this->assertSame(
            ['platform' => [], 'docker_required' => false],
            $catalog->find($missing)['compatibility'],
        );
    }

    public function testFindHonoursCompatibility(): void
    {
        $platform = Compatibility::currentPlatform();
        $hidden = $this->app('hidden/app', [
            'compatibility' => ['platform' => [$platform => false]],
        ]);
        $catalog = new Catalog();

        try {
            $catalog->find($hidden);
            $this->fail('An incompatible app must not be found through the public catalog.');
        } catch (RuntimeException $exception) {
            $this->assertSame('That app is not available in the catalog.', $exception->getMessage());
        }

        $this->assertSame($hidden, $catalog->find($hidden, false)['id']);
    }

    public function testCompatibilityMetadataIsNormalized(): void
    {
        $directory = $this->directory . '/normalized/app';
        mkdir($directory, 0777, true);
        file_put_contents($directory . '/compose.yaml', "services: {}\n");
        file_put_contents(
            $directory . '/metadata.json',
            json_encode([
                'compatibility' => [
                    'platform' => [
                        'AARCH64' => false,
                        'amm64' => true,
                    ],
                    'docker_required' => true,
                ],
            ], JSON_THROW_ON_ERROR),
        );

        $compatibility = (new Catalog())->metadata($directory)['compatibility'];
        $this->assertSame(['arm64' => false, 'amd64' => true], $compatibility['platform']);
        $this->assertTrue($compatibility['docker_required']);
    }

    public function testInvalidCompatibilityMetadataIsRejected(): void
    {
        $directory = $this->directory . '/invalid/app';
        mkdir($directory, 0777, true);
        file_put_contents($directory . '/compose.yaml', "services: {}\n");
        $catalog = new Catalog();
        $cases = [
            [['compatibility' => []], 'compatibility must be a JSON object'],
            [['compatibility' => ['platform' => []]], 'compatibility platform must be a JSON object'],
            [['compatibility' => ['platform' => ['arm64' => 'yes']]], 'platform values must be true or false'],
            [['compatibility' => ['docker_required' => 'yes']], 'docker_required must be true or false'],
            [['compatibility' => ['platform' => ['amd64' => false, 'amm64' => true]]],
                'platform names must not contain duplicates'],
        ];

        foreach ($cases as [$metadata, $message]) {
            file_put_contents(
                $directory . '/metadata.json',
                json_encode($metadata, JSON_THROW_ON_ERROR),
            );

            try {
                $catalog->metadata($directory);
                $this->fail('Invalid compatibility metadata must be rejected.');
            } catch (RuntimeException $exception) {
                $this->assertStringContainsString($message, $exception->getMessage());
            }
        }
    }
}
