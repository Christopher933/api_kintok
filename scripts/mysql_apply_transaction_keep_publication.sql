-- Al registrar o cerrar una venta/renta ya NO se desactiva la propiedad: conserva
-- su estatus de publicacion. Activa/Inactiva significa visible/oculta en el sitio;
-- una vendida o rentada activa aparece en /propiedades/vendidas (nunca en la busqueda normal).
-- Generado desde las definiciones en vivo.

DROP PROCEDURE IF EXISTS property_transaction_register;
DELIMITER $$
CREATE PROCEDURE `property_transaction_register`(
    IN p_property_id INT, IN p_customer_id INT, IN p_transaction_type VARCHAR(20),
    IN p_final_price DECIMAL(14,2), IN p_currency CHAR(3), IN p_notes TEXT, IN p_created_by INT
)
BEGIN
    DECLARE v_business_status_id INT;
    DECLARE v_publication_status_id INT;
    DECLARE v_active_transaction_id INT;
    DECLARE v_active_transaction_type VARCHAR(20);
    DECLARE v_property_exists INT;
    DECLARE v_property_transaction_id INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    START TRANSACTION;
    SELECT id INTO v_property_exists FROM property WHERE id = p_property_id FOR UPDATE;
    IF v_property_exists IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Propiedad no encontrada'; END IF;
    SELECT id, transaction_type INTO v_active_transaction_id, v_active_transaction_type
      FROM property_transaction WHERE property_id=p_property_id AND status='activa'
     ORDER BY transaction_date DESC, id DESC LIMIT 1;
    IF v_active_transaction_id IS NOT NULL THEN
        IF v_active_transaction_type='apartado' AND p_transaction_type='venta' THEN
            UPDATE property_transaction SET status='cerrada',
                notes=CONCAT(IFNULL(notes,''),' | Cerrado automáticamente al registrar venta')
             WHERE id=v_active_transaction_id;
            UPDATE transaction_reservation SET applied_to_sale=1 WHERE transaction_id=v_active_transaction_id;
        ELSE
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='La propiedad ya tiene una transacción activa. Cancélala o ciérrala antes de registrar otra.';
        END IF;
    END IF;
    IF p_transaction_type='apartado' THEN
        SELECT id INTO v_business_status_id FROM property_business_status WHERE name='apartado' LIMIT 1;
        SELECT id INTO v_publication_status_id FROM property_publication_status WHERE name='activo' LIMIT 1;
    ELSEIF p_transaction_type='venta' THEN
        SELECT id INTO v_business_status_id FROM property_business_status WHERE name='vendido' LIMIT 1;
        SELECT publication_status_id INTO v_publication_status_id FROM property WHERE id=p_property_id;
    ELSEIF p_transaction_type='renta' THEN
        SELECT id INTO v_business_status_id FROM property_business_status WHERE name='rentado' LIMIT 1;
        SELECT publication_status_id INTO v_publication_status_id FROM property WHERE id=p_property_id;
    ELSE
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='transaction_type inválido. Usa: apartado, venta o renta';
    END IF;
    INSERT INTO property_transaction (property_id,customer_id,transaction_type,status,final_price,currency,notes,created_by)
    VALUES (p_property_id,p_customer_id,p_transaction_type,'activa',p_final_price,p_currency,p_notes,p_created_by);
    SET v_property_transaction_id=LAST_INSERT_ID();
    UPDATE property SET business_status_id=v_business_status_id, publication_status_id=v_publication_status_id WHERE id=p_property_id;
    INSERT INTO property_status_history (property_id,publication_status_id,business_status_id,changed_by,change_notes)
    VALUES (p_property_id,v_publication_status_id,v_business_status_id,p_created_by,
            CONCAT('Cambio automático por transacción: ',p_transaction_type,'. ',IFNULL(p_notes,'')));
    COMMIT;
    SELECT v_property_transaction_id AS property_transaction_id;
END
$$
DELIMITER ;

DROP PROCEDURE IF EXISTS property_transaction_close;
DELIMITER $$
CREATE PROCEDURE `property_transaction_close`(
            IN p_transaction_id INT,
            IN p_close_reason TEXT,
            IN p_closed_by INT
        )
BEGIN
            DECLARE v_property_id INT;
            DECLARE v_transaction_type VARCHAR(20);
            DECLARE v_current_status VARCHAR(20);
            DECLARE v_business_status_id INT;
            DECLARE v_publication_status_id INT;
            DECLARE v_reason TEXT;
            DECLARE v_open_balances INT DEFAULT 0;

            DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;

            SELECT pt.property_id, pt.transaction_type, pt.status
              INTO v_property_id, v_transaction_type, v_current_status
              FROM property_transaction pt
             WHERE pt.id = p_transaction_id LIMIT 1;

            IF v_property_id IS NULL THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Transacción no encontrada';
            END IF;
            IF v_current_status = 'cerrada' THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La transacción ya está cerrada';
            END IF;
            IF v_current_status = 'cancelada' THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No se puede cerrar una transacción cancelada';
            END IF;

            IF v_transaction_type = 'venta' THEN
                SELECT id INTO v_business_status_id FROM property_business_status WHERE name = 'vendido' LIMIT 1;
                SELECT publication_status_id INTO v_publication_status_id FROM property WHERE id = v_property_id;
            ELSE
                SELECT id INTO v_business_status_id FROM property_business_status WHERE name = 'disponible' LIMIT 1;
                SELECT id INTO v_publication_status_id FROM property_publication_status WHERE name = 'activo' LIMIT 1;
            END IF;

            IF v_business_status_id IS NULL OR v_publication_status_id IS NULL THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No se encontraron los catálogos de estado de propiedad requeridos';
            END IF;

            IF v_transaction_type = 'renta' THEN
                SELECT COUNT(*) INTO v_open_balances
                  FROM rent_payment rp
                 WHERE rp.transaction_id = p_transaction_id
                   AND (rp.amount_due - rp.amount_paid + IFNULL(rp.late_fee, 0)) > 0;
                IF v_open_balances > 0 THEN
                    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No se puede cerrar la renta con adeudos pendientes';
                END IF;
            END IF;

            IF v_transaction_type = 'venta' THEN
                SELECT COUNT(*) INTO v_open_balances
                  FROM sale_payment sp
                 WHERE sp.transaction_id = p_transaction_id
                   AND (sp.amount_due - sp.amount_paid + IFNULL(sp.late_fee, 0)) > 0;
                IF v_open_balances > 0 THEN
                    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No se puede cerrar la venta con adeudos pendientes';
                END IF;
            END IF;

            SET v_reason = COALESCE(NULLIF(TRIM(p_close_reason), ''), 'Cierre de transacción');

            START TRANSACTION;

            UPDATE property_transaction
               SET status = 'cerrada',
                   notes = CASE
                             WHEN notes IS NULL OR notes = '' THEN CONCAT(v_reason, ' (cerrada)')
                             ELSE CONCAT(notes, ' | ', v_reason, ' (cerrada)')
                           END
             WHERE id = p_transaction_id;

            UPDATE property
               SET business_status_id = v_business_status_id,
                   publication_status_id = v_publication_status_id
             WHERE id = v_property_id;

            INSERT INTO property_status_history (property_id, publication_status_id, business_status_id, changed_by, change_notes)
            VALUES (v_property_id, v_publication_status_id, v_business_status_id, p_closed_by,
                    CONCAT('Cierre de transacción #', p_transaction_id, ': ', v_reason));

            COMMIT;

            SELECT p_transaction_id AS property_transaction_id, 'cerrada' AS status,
                   v_transaction_type AS transaction_type, v_property_id AS property_id;
        END
$$
DELIMITER ;
