<?php
// do not touch
namespace App\Controllers;

use App\Libraries\Catalog;
use App\Libraries\Deployment;
use CodeIgniter\HTTP\ResponseInterface;

class Sidebar extends BaseController
{
    public function index(): ResponseInterface
    {
        $catalog = new Catalog();
        $deployment = new Deployment($catalog);
        $apps = $catalog->catalog();
        $running = $deployment->runningApps($apps);
        $links = [['name' => 'Documentation', 'href' => '/docs/']];

        foreach ($apps as $app) {
            if (! $running[$app['id']]) {
                continue;
            }

            $link = ['name' => $app['name']];
            if ($app['caddyPath'] !== null) {
                $link['href'] = $app['caddyPath'];
            }
            if ($app['port'] !== null) {
                $link['port'] = $app['port'];
            }
            if (isset($link['href']) || isset($link['port'])) {
                $links[] = $link;
            }
        }

        return $this->response
            ->setHeader('Cache-Control', 'no-store')
            ->setHeader('X-Content-Type-Options', 'nosniff')
            ->setJSON($links);
    }
}
