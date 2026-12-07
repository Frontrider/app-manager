<?php

use CodeIgniter\Test\CIUnitTestCase;

final class ImageCatalogTest extends CIUnitTestCase
{
    public function testBundledComposeFilesDoNotBuildImagesLocally(): void
    {
        $files = array_merge(
            [ROOTPATH . 'compose.yaml'],
            glob(ROOTPATH . 'apps/*/*/docker-compose.yaml') ?: [],
            glob(ROOTPATH . 'apps/*/*/compose.yaml') ?: [],
        );
        $this->assertNotEmpty($files);

        foreach ($files as $file) {
            $contents = file_get_contents($file);
            $this->assertIsString($contents);
            $this->assertDoesNotMatchRegularExpression(
                '/^[ \t]{2,}build:/m',
                $contents,
                'Compose files must use images published by the image workflow: ' . $file,
            );
            $this->assertDoesNotMatchRegularExpression(
                '/^[ \t]{2,}image:[ \t]*["\']?localhost-/m',
                $contents,
                'Compose files must not reference locally built images: ' . $file,
            );
        }
    }

    public function testEveryBundledDockerfileIsInTheInventory(): void
    {
        $dockerfiles = array_merge(
            glob(ROOTPATH . 'images/*/*/Dockerfile') ?: [],
            glob(ROOTPATH . 'images/*/*/*.Dockerfile') ?: [],
        );
        $dockerfiles = array_values(array_unique(array_map(
            static fn (string $file): string => substr($file, strlen(ROOTPATH)),
            $dockerfiles,
        )));
        sort($dockerfiles);

        $contents = file_get_contents(ROOTPATH . '.github/images.json');
        $this->assertIsString($contents);
        $images = json_decode($contents, true, 512, JSON_THROW_ON_ERROR)['images'];
        $inventory = array_values(array_unique(array_filter(
            array_column($images, 'dockerfile'),
            static fn (string $file): bool => str_starts_with($file, 'images/'),
        )));
        sort($inventory);

        $this->assertSame($dockerfiles, $inventory);
    }

    public function testAppFoldersContainOnlyDeploymentFiles(): void
    {
        $allowed = [
            'docker-compose.yaml', 'docker-compose.yml',
            'compose.yaml', 'compose.yml',
            'metadata.json', 'readme.md', 'header.png', 'env', 'setup.sh',
        ];
        $directories = glob(ROOTPATH . 'apps/*/*', GLOB_ONLYDIR) ?: [];
        $this->assertNotEmpty($directories);

        foreach ($directories as $directory) {
            foreach (scandir($directory) ?: [] as $entry) {
                if ($entry === '.' || $entry === '..' || is_dir($directory . '/' . $entry)) {
                    continue;
                }
                $this->assertTrue(
                    in_array($entry, $allowed, true) || fnmatch('logo-*.webp', $entry),
                    'Image build sources must live under images/: ' . $directory . '/' . $entry,
                );
            }
        }
    }

    public function testImageInventoryReferencesExistingBuildFiles(): void
    {
        $contents = file_get_contents(ROOTPATH . '.github/images.json');
        $this->assertIsString($contents);
        $images = json_decode($contents, true, 512, JSON_THROW_ON_ERROR)['images'];
        $this->assertNotEmpty($images);

        $names = [];
        $repositories = [];
        foreach ($images as $image) {
            foreach (['name', 'repository', 'context', 'dockerfile', 'target', 'platforms', 'paths'] as $key) {
                $this->assertArrayHasKey($key, $image);
            }
            $this->assertNotContains($image['name'], $names);
            $this->assertNotContains($image['repository'], $repositories);
            $names[] = $image['name'];
            $repositories[] = $image['repository'];

            $this->assertDirectoryExists(ROOTPATH . $image['context']);
            $this->assertFileExists(ROOTPATH . $image['dockerfile']);
            $this->assertNotEmpty($image['paths']);
        }
    }
}
