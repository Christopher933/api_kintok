-- sale_payment_generate: el ultimo pago absorbe el redondeo para que el saldo cierre en 0.
-- Generado desde la definicion en vivo; solo cambia el monto del ultimo pago.
DROP PROCEDURE IF EXISTS sale_payment_generate;
DELIMITER $$
CREATE PROCEDURE `sale_payment_generate`(
    IN p_transaction_id INT
)
BEGIN
    DECLARE v_start_date        DATE;
    DECLARE v_payment_day       TINYINT;
    DECLARE v_saldo             DECIMAL(14,2);
    DECLARE v_tasa_mensual      DECIMAL(18,10);
    DECLARE v_factor_mensual    DECIMAL(18,4);
    DECLARE v_plazo             SMALLINT;
    DECLARE v_currency          CHAR(3);
    DECLARE v_mensualidad       DECIMAL(14,2);
    DECLARE v_pago              DECIMAL(14,2);
    DECLARE v_counter           SMALLINT DEFAULT 1;
    DECLARE v_current           DATE;
    DECLARE v_due_date          DATE;
    DECLARE v_interest          DECIMAL(14,2);
    DECLARE v_capital           DECIMAL(14,2);
    DECLARE v_balance_before    DECIMAL(14,2);
    DECLARE v_balance_after     DECIMAL(14,2);
    DECLARE v_last_day          INT;

    SELECT ts.start_date, ts.payment_day, ts.saldo_financiar,
           ts.tasa_interes_anual / 100 / 12, ts.plazo_meses, pt.currency
      INTO v_start_date, v_payment_day, v_saldo,
           v_tasa_mensual, v_plazo, v_currency
      FROM transaction_sale ts
      JOIN property_transaction pt ON pt.id = ts.transaction_id
     WHERE ts.transaction_id = p_transaction_id;

    IF v_saldo IS NULL THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'No se encontró la venta financiada para esta transacción';
    END IF;

    SET v_factor_mensual = ROUND(1 + v_tasa_mensual, 4);

    -- Mensualidad fija estilo Excel legacy:
    -- saldo_k = (saldo_{k-1} - pago) * factor_mensual
    IF v_tasa_mensual = 0 THEN
        SET v_mensualidad = ROUND(v_saldo / v_plazo, 2);
    ELSE
        SET v_mensualidad = ROUND(
            v_saldo * POW(v_factor_mensual, v_plazo - 1) * (v_factor_mensual - 1) /
            (POW(v_factor_mensual, v_plazo) - 1),
            2
        );
    END IF;

    -- Eliminar pagos previos para poder regenerar
    DELETE FROM sale_payment WHERE transaction_id = p_transaction_id;

    SET v_current = DATE(CONCAT(YEAR(v_start_date), '-', LPAD(MONTH(v_start_date), 2, '0'), '-01'));
    SET v_last_day = DAY(LAST_DAY(v_current));
    SET v_due_date = DATE(CONCAT(
        YEAR(v_current), '-',
        LPAD(MONTH(v_current), 2, '0'), '-',
        LPAD(IF(v_payment_day > v_last_day, v_last_day, v_payment_day), 2, '0')
    ));
    IF v_due_date < v_start_date THEN
        SET v_current = DATE_ADD(v_current, INTERVAL 1 MONTH);
    END IF;

    WHILE v_counter <= v_plazo DO
        SET v_last_day  = DAY(LAST_DAY(v_current));
        SET v_due_date  = DATE(CONCAT(
            YEAR(v_current), '-',
            LPAD(MONTH(v_current), 2, '0'), '-',
            LPAD(IF(v_payment_day > v_last_day, v_last_day, v_payment_day), 2, '0')
        ));

        SET v_balance_before = v_saldo;
        -- La mensualidad va redondeada a centavos; el ultimo pago liquida el saldo
        -- exacto para que el credito cierre en 0 (antes quedaban p. ej. $0.20).
        SET v_pago = IF(v_counter = v_plazo, v_saldo, v_mensualidad);
        IF v_tasa_mensual = 0 THEN
            SET v_interest = 0;
            SET v_capital = v_pago;
            SET v_balance_after = ROUND(v_saldo - v_pago, 2);
        ELSE
            SET v_balance_after = ROUND((v_saldo - v_pago) * v_factor_mensual, 2);
            SET v_interest = ROUND((v_saldo - v_pago) * (v_factor_mensual - 1), 2);
            SET v_capital = ROUND(v_pago - v_interest, 2);
        END IF;
        IF ABS(v_balance_after) < 0.01 THEN
            SET v_balance_after = 0;
        END IF;
        SET v_saldo         = v_balance_after;

        INSERT INTO sale_payment (
            transaction_id, payment_number, due_date, amount_due,
            capital, interest, balance_before, balance_after, currency, status
        ) VALUES (
            p_transaction_id, v_counter, v_due_date, v_pago,
            v_capital, v_interest, v_balance_before, v_balance_after, v_currency, 'pendiente'
        );

        SET v_current = DATE_ADD(v_current, INTERVAL 1 MONTH);
        SET v_counter = v_counter + 1;
    END WHILE;

    SELECT COUNT(*) AS payments_generated FROM sale_payment WHERE transaction_id = p_transaction_id;
END
$$
DELIMITER ;
