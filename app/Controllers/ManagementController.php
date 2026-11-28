<?php

namespace App\Controllers;

use App\Libraries\Catalog;
use App\Libraries\Deployment;
use App\Libraries\LoggingModel;
use CodeIgniter\Exceptions\PageNotFoundException;
use CodeIgniter\HTTP\ResponseInterface;
use RuntimeException;

class ManagementController extends BaseController
{
    public function index(string $id): ResponseInterface
    {
        $catalog = new Catalog();
        $deployment = new Deployment($catalog);

        try {
            $app = $catalog->find($id);
        } catch (RuntimeException $exception) {
            throw PageNotFoundException::forPageNotFound($exception->getMessage());
        }

        $isRunning = null;
        $blockedBy = null;
        try {
            $apps = $catalog->catalog();
            $running = $deployment->runningApps($apps);
            $isRunning = $running[$app['id']] ?? false;
            $blockedBy = $catalog->installationBlocks($apps, $running)[$app['id']] ?? null;
        } catch (RuntimeException $exception) {
            log_message('error', 'Could not read app status: {message}', [
                'message' => $exception->getMessage(),
            ]);
        }

        $usage = null;
        try {
            $activity = array_column($deployment->applicationActivity(), null, 'id');
            $appActivity = $activity[$app['id']] ?? null;
            if ($appActivity !== null) {
                $usage = [
                    'cpuPercent' => $appActivity['cpuPercent'],
                    'memoryBytes' => $appActivity['memoryBytes'],
                    'containers' => count($appActivity['containers']),
                ];
            }
        } catch (RuntimeException | \JsonException $exception) {
            log_message('error', 'Could not read app resource usage: {message}', [
                'message' => $exception->getMessage(),
            ]);
        }

        return $this->response
            ->setHeader('Cache-Control', 'no-store')
            ->setHeader('X-Content-Type-Options', 'nosniff')
            ->setBody(view('app_manage', [
                'app' => $app,
                'category' => $catalog->category($app),
                'isRunning' => $isRunning,
                'blockedBy' => $blockedBy,
                'usage' => $usage,
                'logLines' => (new LoggingModel())->logLines('Loading logs...'),
            ]));
    }

    public function logOutput(string $id): ResponseInterface
    {
        session()->close();
        $catalog = new Catalog();
        $deployment = new Deployment($catalog);
        try {
            $app = $catalog->find($id);
        } catch (RuntimeException $exception) {
            throw PageNotFoundException::forPageNotFound($exception->getMessage());
        }

        $this->response
            ->setContentType('text/html', 'UTF-8')
            ->setHeader('Cache-Control', 'no-store')
            ->setHeader('X-Content-Type-Options', 'nosniff');
        $logging = new LoggingModel();
        try {
            $logs = $logging->plainTextLogs($deployment->logs($app));
        } catch (RuntimeException $exception) {
            log_message('error', 'Could not read app logs: {message}', ['message' => $exception->getMessage()]);
            return $this->response->setStatusCode(500)
                ->setBody(view('partials/log_output', [
                    'app' => $app,
                    'lines' => $logging->logLines('Could not read logs: ' . $exception->getMessage()),
                ]));
        }

        return $this->response->setBody(view('partials/log_output', [
            'app' => $app,
            'lines' => $logging->logLines($logs),
        ]));
    }
}
