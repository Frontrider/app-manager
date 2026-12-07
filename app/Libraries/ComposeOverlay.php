<?php

namespace App\Libraries;

/**
 * Runs the compose-overlay CLI for catalog application lifecycle commands.
 *
 * compose-overlay resolves the project folder and compose file, selects
 * Docker Compose or the embedded udocker-compose backend, and applies the
 * volume/secret handling those backends need. Engine-level inspection and
 * container logs still use DockerCli directly.
 */
class ComposeOverlay
{
    private string $binary;
    private DockerCli $runner;

    public function __construct(?string $binary = null, ?DockerCli $runner = null)
    {
        $this->binary = $binary ?? (getenv('COMPOSE_OVERLAY_BIN') ?: 'compose-overlay');
        $this->runner = $runner ?? new DockerCli();
    }

    public function binary(): string
    {
        return $this->binary;
    }

    /**
     * Options shared by every compose-overlay subcommand.
     *
     * @param array{file: string, project: string} $app
     * @return list<string>
     */
    public function projectArguments(array $app, ?string $envFile = null): array
    {
        $arguments = [
            '--project-name',
            $app['project'],
            '--file',
            $app['file'],
            '-C',
            dirname($app['file']),
        ];
        if ($envFile !== null) {
            array_push($arguments, '--env-file', $envFile);
        }

        return $arguments;
    }

    /**
     * @param list<string> $arguments
     */
    public function run(
        array $arguments,
        ?array $environment = null,
        bool $mergeOutput = false,
        ?string $logFile = null,
    ): string {
        return $this->runner->run(
            array_merge([$this->binary], $arguments),
            $environment,
            $mergeOutput,
            $logFile,
        );
    }
}
