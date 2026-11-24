package org.madi.demo.controller;

import java.util.concurrent.atomic.AtomicLong;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/**
 * Тестовый эндпоинт для демонстрации SLI/SLO/SLA: добавляет задержку ответа и/или возвращает 500.
 * Нужен только для скринкаста (описан в Отчёте.md среди изменений приложения), в production не
 * используется.
 */
@RestController
@RequestMapping("/api/chaos")
public class ChaosController {

    private final AtomicLong delayMs = new AtomicLong(0);

    private volatile boolean fail = false;

    @PostMapping("/config")
    public ResponseEntity<String> config(
            @RequestParam(defaultValue = "0") long delayMs,
            @RequestParam(defaultValue = "false") boolean fail) {
        this.delayMs.set(delayMs);
        this.fail = fail;
        return ResponseEntity.ok("chaos config: delayMs=" + delayMs + ", fail=" + fail);
    }

    @GetMapping("/probe")
    public ResponseEntity<String> probe() throws InterruptedException {
        long delay = delayMs.get();
        if (delay > 0) {
            Thread.sleep(delay);
        }
        if (fail) {
            return ResponseEntity.status(HttpStatus.INTERNAL_SERVER_ERROR)
                    .body("chaos: synthetic failure");
        }
        return ResponseEntity.ok("ok");
    }
}
