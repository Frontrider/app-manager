<?= $this->include('partials/header') ?>

<?php
$categoryUrl = site_url('category/' . implode('/', array_map(
    'rawurlencode',
    explode(' / ', $category),
)));
?>
<main class="section">
    <div class="container">
        <a class="button is-light mb-5" href="<?= esc($categoryUrl, 'attr') ?>">Back to applications</a>

        <?= view('partials/management_header', [
            'app' => $app,
            'category' => $category,
            'isRunning' => $isRunning,
            'blockedBy' => $blockedBy ?? null,
            'usage' => $usage ?? null,
        ]) ?>

        <div class="buttons mb-5">
            <?php if ($isRunning === true): ?>
                <form action="<?= esc(site_url('apps/' . $app['id'] . '/uninstall'), 'attr') ?>" method="post">
                    <?= csrf_field() ?>
                    <button class="button is-warning is-light" type="submit">Stop application</button>
                </form>
                <form action="<?= esc(site_url('apps/' . $app['id'] . '/restart'), 'attr') ?>" method="post">
                    <?= csrf_field() ?>
                    <input type="hidden" name="return_to" value="manage">
                    <button class="button is-info is-light" type="submit">Restart containers</button>
                </form>
            <?php else: ?>
                <button class="button is-primary" type="button"
                        hx-get="<?= esc(site_url('apps/' . $app['id'] . '/configure'), 'attr') ?>"
                        hx-target="#modal-container"
                        hx-swap="innerHTML"
                        hx-indicator="#modal-loading"
                        hx-disabled-elt="this"
                        <?= ($isRunning === false && $blockedBy === null) ? '' : 'disabled' ?>>Start application</button>
            <?php endif ?>
            <form action="<?= esc(site_url('apps/' . $app['id'] . '/refresh'), 'attr') ?>" method="post">
                <?= csrf_field() ?>
                <input type="hidden" name="return_to" value="manage">
                <button class="button is-link is-light" type="submit"
                        title="Pull, rebuild, and recreate all containers for this application."
                        <?= ($isRunning === null || $blockedBy !== null) ? 'disabled' : '' ?>>Rebuild containers</button>
            </form>
            <button class="button is-danger is-light" type="button"
                    hx-get="<?= esc(site_url('apps/' . $app['id'] . '/delete-data'), 'attr') ?>"
                    hx-target="#modal-container"
                    hx-swap="innerHTML"
                    hx-indicator="#modal-loading"
                    hx-disabled-elt="this"
                    <?= $isRunning === false ? '' : 'disabled' ?>>Delete local data</button>
        </div>

        <section>
            <p class="help mb-3">Deployment output while an app is starting, the latest startup failure, and the last 100 lines per container. Refreshes every 3 seconds. A successful start clears the saved failure.</p>
            <p class="help is-danger mb-3"
               role="status"
               hx-get="<?= esc(site_url('apps/' . $app['id'] . '/manage/logs/output'), 'attr') ?>"
               hx-trigger="load every 3s"
               hx-target="#logs"
               hx-swap="morph"
            ></p>
            <?= view('partials/log_output', ['app' => $app, 'lines' => $logLines]) ?>
        </section>
    </div>
</main>

<?= $this->include('partials/footer') ?>
