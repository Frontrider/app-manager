<?php
$titleId = 'deploy-title-' . $app['id'];
?>
<div class="modal is-active" id="deploy-modal" role="dialog" aria-modal="true"
     aria-labelledby="<?= esc($titleId, 'attr') ?>"
     hx-on:click="if (event.target === this || event.target.closest('[data-modal-close]')) closeHtmxModal()">
    <div class="modal-background" data-modal-close></div>
    <div class="modal-card">
        <header class="modal-card-head">
            <p class="modal-card-title" id="<?= esc($titleId, 'attr') ?>">
                <?= !empty($environmentFields) ? 'Configure' : 'Deploy' ?> <?= esc($app['name']) ?>
            </p>
            <button class="delete" type="button" aria-label="Close deployment" data-modal-close></button>
        </header>
        <form action="<?= esc(site_url('apps/' . $app['id'] . '/install'), 'attr') ?>"
              method="post">
            <?= csrf_field() ?>
            <section class="modal-card-body">
                <?php if (!empty($environmentFields)): ?>
                    <p class="mb-4">These values will be saved for future starts.</p>
                    <?php foreach ($environmentFields as $name => $field): ?>
                        <?php
                        $isArray = str_ends_with($name, '_ARRAY');
                        $inputType = preg_match('/PASS|SECRET|TOKEN|KEY/i', $name) ? 'password' : 'text';
                        $arrayValues = [$field['value']];
                        if ($isArray) {
                            $raw = trim($field['value']);
                            $decoded = null;
                            if (str_starts_with($raw, '[')) {
                                $decoded = json_decode($raw, true);
                            }
                            if (is_array($decoded) && array_is_list($decoded)) {
                                $arrayValues = array_map(
                                    static fn ($item): string => is_scalar($item) ? (string) $item : '',
                                    $decoded,
                                );
                            } elseif ($raw !== '') {
                                $arrayValues = explode(',', $field['value']);
                            } else {
                                $arrayValues = [''];
                            }
                            if ($arrayValues === []) {
                                $arrayValues = [''];
                            }
                        }
                        ?>
                        <div class="field"<?= $isArray ? ' data-array-field' : '' ?>>
                            <label class="label"
                                   for="environment-<?= esc($app['id'] . '-' . $name . ($isArray ? '-0' : ''), 'attr') ?>"><?= esc($name) ?></label>
                            <?php if ($isArray): ?>
                                <div data-array-rows>
                                    <?php foreach ($arrayValues as $index => $item): ?>
                                        <div class="field has-addons mb-2" data-array-row>
                                            <div class="control is-expanded">
                                                <input class="input"
                                                       type="<?= $inputType ?>"
                                                       id="environment-<?= esc($app['id'] . '-' . $name . '-' . $index, 'attr') ?>"
                                                       name="environment[<?= esc($name, 'attr') ?>][]"
                                                       value="<?= esc($item, 'attr') ?>"
                                                       autocomplete="off">
                                            </div>
                                            <div class="control">
                                                <button class="button" type="button"
                                                        data-array-remove>Remove</button>
                                            </div>
                                        </div>
                                    <?php endforeach ?>
                                </div>
                                <button class="button is-small" type="button"
                                        data-array-add>Add value</button>
                            <?php else: ?>
                                <div class="control">
                                    <input class="input"
                                           type="<?= $inputType ?>"
                                           id="environment-<?= esc($app['id'] . '-' . $name, 'attr') ?>"
                                           name="environment[<?= esc($name, 'attr') ?>]"
                                           value="<?= esc($field['value'], 'attr') ?>"
                                           autocomplete="off">
                                </div>
                            <?php endif ?>
                            <?php if ($field['description'] !== ''): ?>
                                <p class="help" style="white-space: pre-line"><?= esc($field['description']) ?></p>
                            <?php endif ?>
                        </div>
                    <?php endforeach ?>
                <?php endif ?>
                <p class="mb-2"><strong>Applications that will be blocked</strong></p>
                <?php if ($willBlock === []): ?>
                    <p class="help">No other applications share a singleton tag with this one.</p>
                <?php else: ?>
                    <ul>
                        <?php foreach ($willBlock as $blockedName): ?>
                            <li><?= esc($blockedName) ?></li>
                        <?php endforeach ?>
                    </ul>
                <?php endif ?>
            </section>
            <footer class="modal-card-foot">
                <div class="buttons">
                    <button class="button is-primary" type="submit" data-modal-primary
                            aria-live="polite">
                        <?= !empty($environmentFields) ? 'Save and start' : 'Deploy' ?>
                    </button>
                    <button class="button" type="button" data-modal-close>Cancel</button>
                </div>
            </footer>
        </form>
    </div>
</div>
