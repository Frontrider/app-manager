<?php
$status = $isRunning === true
    ? ['label' => 'Running', 'class' => 'is-success']
    : ($isRunning === false
        ? ['label' => 'Stopped', 'class' => 'is-light']
        : ['label' => 'Unknown', 'class' => 'is-warning']);
$description = trim((string) ($app['description'] ?? ''));
$usage = $usage ?? ['cpuPercent' => 0.0, 'memoryBytes' => 0, 'containers' => 0];
$hasUsage = ($usage['containers'] ?? 0) > 0;
$formatBytes = static function (int $bytes): string {
    if ($bytes <= 0) {
        return '0 B';
    }
    $units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
    $power = min((int) floor(log($bytes, 1024)), count($units) - 1);

    return number_format($bytes / (1024 ** $power), $power === 0 ? 0 : 1) . ' ' . $units[$power];
};
$cpuLabel = $hasUsage ? number_format((float) $usage['cpuPercent'], 1) . '%' : '—';
$memoryLabel = $hasUsage ? $formatBytes((int) $usage['memoryBytes']) : '—';
$categoryUrl = site_url('category/' . implode('/', array_map(
    'rawurlencode',
    explode(' / ', $category),
)));
?>
<section class="box mb-5" aria-labelledby="manage-title">
    <div class="columns is-vcentered">
        <div class="column is-narrow has-text-centered">
            <figure class="image is-128x128 is-inline-block has-background-light p-2">
                <img src="<?= esc(site_url('apps/' . $app['id'] . '/logo'), 'attr') ?>"
                     alt="<?= esc($app['name'], 'attr') ?> logo">
            </figure>
        </div>
        <div class="column">
            <div class="level mb-2">
                <div class="level-left">
                    <h1 id="manage-title" class="title is-4 mb-0"><?= esc($app['name']) ?></h1>
                </div>
                <div class="level-right">
                    <span class="tag <?= esc($status['class'], 'attr') ?>"><?= esc($status['label']) ?></span>
                </div>
            </div>
            <div class="tags mb-3">
                <a class="tag is-light" href="<?= esc($categoryUrl, 'attr') ?>"><?= esc($category) ?></a>
                <?php if ($app['recommended'] ?? false): ?>
                    <span title="Recommended application" class="tag is-info is-light">Recommended</span>
                <?php endif ?>
                <?php if ($app['protected'] ?? false): ?>
                    <span title="Will not shut down if the server is overloaded"
                          class="tag is-success is-light">Protected</span>
                <?php endif ?>
                <?php if ($app['restartOnConfigChange'] ?? false): ?>
                    <span class="tag is-warning is-light">Restart on configuration change</span>
                <?php endif ?>
            </div>
            <div class="level is-mobile mt-4" aria-label="Application resource usage">
                <div class="level-item has-text-centered">
                    <div>
                        <p class="heading">CPU</p>
                        <p class="title is-5 mb-0"><?= esc($cpuLabel) ?></p>
                    </div>
                </div>
                <div class="level-item has-text-centered">
                    <div>
                        <p class="heading">RAM</p>
                        <p class="title is-5 mb-0"><?= esc($memoryLabel) ?></p>
                    </div>
                </div>
            </div>
            <?php if (($blockedBy ?? null) !== null): ?>
                <p class="help mb-3">Deployment blocked by <strong><?= esc($blockedBy) ?>.</strong></p>
            <?php endif ?>
            <?php if ($description !== ''): ?>
                <div class="content"><?= (new \League\CommonMark\GithubFlavoredMarkdownConverter([
                    'html_input' => 'escape',
                    'allow_unsafe_links' => false,
                    'max_nesting_level' => 50,
                ]))->convert($description) ?></div>
            <?php endif ?>
            <?php if (($isRunning && $app['caddyPath'] !== null) || $app['website'] !== null): ?>
                <div class="buttons">
                    <?php if ($isRunning && $app['caddyPath'] !== null): ?>
                        <a class="button is-text" target="_blank" rel="noopener"
                           href="<?= esc($app['caddyPath'], 'attr') ?>">Open page</a>
                    <?php endif ?>
                    <?php if ($app['website'] !== null): ?>
                        <a class="button is-text" target="_blank" rel="noopener"
                           href="<?= esc($app['website'], 'attr') ?>">Official website</a>
                    <?php endif ?>
                </div>
            <?php endif ?>
        </div>
    </div>
</section>
