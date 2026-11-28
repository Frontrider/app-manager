<?php

namespace App\Controllers;

use CodeIgniter\HTTP\ResponseInterface;

/**
 * @deprecated Use ManagementController. Kept for backwards-compatible callers.
 */
class LoggingController extends ManagementController
{
    public function logs(string $id): ResponseInterface
    {
        return $this->index($id);
    }
}
