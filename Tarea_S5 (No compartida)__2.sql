/* TRABAJO SUMATIVA SEMANA 5
   OBJETIVO: Procesar aportes SBIF mediante bloques anónimos PL/SQL.
   ESTRUCTURAS USADAS: Varray, Record, Cursores Explícitos, Excepciones y MERGE.
*/

SET SERVEROUTPUT ON;
SET VERIFY OFF;

DECLARE
    -- [REQUISITO K] VARRAY: Almacena tipos de transacciones para control lógico
    TYPE t_v_tipos IS VARRAY(2) OF VARCHAR2(50);
    v_tipos t_v_tipos := t_v_tipos('AVANCE EN EFECTIVO', 'SÚPER AVANCE EN EFECTIVO');

    -- [REQUISITO L] RECORD: Estructura para cálculos matemáticos en memoria
    TYPE r_calculos IS RECORD (
        m_base    NUMBER,
        p_aplic   NUMBER,
        m_aporte  NUMBER
    );
    v_calc r_calculos;

    -- Variables de control y contadores [REQUISITO M]
    v_anio_proc      NUMBER := &Ingrese_Anio_a_Procesar; 
    v_cont           NUMBER := 0;
    v_total_tab      NUMBER := 0;

    -- [REQUISITO J] EXCEPCIONES:
    e_monto_bajo    EXCEPTION; -- Definida por el Usuario
    e_fk_error      EXCEPTION; -- No Predefinida (Error de Integridad)
    PRAGMA EXCEPTION_INIT(e_fk_error, -2291);
    -- La predefinida (OTHERS) se encuentra en la sección EXCEPTION

    -- [REQUISITO B] CURSOR EXPLÍCITO: Sin parámetros para obtener transacciones
    CURSOR c_trans IS
        SELECT 
            cl.numrun || '-' || cl.dvrun as v_rut, 
            cl.pnombre || ' ' || cl.appaterno as v_nom,
            tc.nro_tarjeta as v_tarj,
            ttc.fecha_transaccion as v_fec,
            ttt.nombre_tptran_tarjeta as v_tipo,
            ttc.monto_total_transaccion as v_monto
        FROM transaccion_tarjeta_cliente ttc
        JOIN tarjeta_cliente tc ON ttc.nro_tarjeta = tc.nro_tarjeta
        JOIN cliente cl ON tc.numrun = cl.numrun
        JOIN tipo_transaccion_tarjeta ttt ON ttc.cod_tptran_tarjeta = ttt.cod_tptran_tarjeta
        WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = v_anio_proc
          AND UPPER(ttt.nombre_tptran_tarjeta) IN (v_tipos(1), v_tipos(2));

    -- [REQUISITO C] CURSOR EXPLÍCITO: Con parámetros para buscar tramos según monto
    CURSOR c_tramo (p_monto NUMBER) IS
        SELECT porc_aporte_sbif
        FROM tramo_aporte_sbif
        WHERE p_monto BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;

BEGIN
    -- [REQUISITO G] Limpieza de tablas antes del procesamiento masivo
    EXECUTE IMMEDIATE 'TRUNCATE TABLE DETALLE_APORTE_SBIF';
    EXECUTE IMMEDIATE 'TRUNCATE TABLE RESUMEN_APORTE_SBIF';

    -- Conteo previo para control de transacción (Commit/Rollback)
    SELECT COUNT(*) INTO v_total_tab
    FROM transaccion_tarjeta_cliente ttc
    JOIN tipo_transaccion_tarjeta ttt ON ttc.cod_tptran_tarjeta = ttt.cod_tptran_tarjeta
    WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = v_anio_proc
      AND UPPER(ttt.nombre_tptran_tarjeta) IN (v_tipos(1), v_tipos(2));

    DBMS_OUTPUT.PUT_LINE('--- PROCESAMIENTO INICIADO ---');

    -- Iteración del Cursor Principal
    FOR r IN c_trans LOOP
        -- Validación Lógica: Uso de Excepción de Usuario
        IF r.v_monto <= 0 THEN RAISE e_monto_bajo; END IF;

        v_calc.m_base := r.v_monto;

        -- Uso del Cursor Paramétrico para obtener porcentaje SBIF
        OPEN c_tramo(v_calc.m_base);
        FETCH c_tramo INTO v_calc.p_aplic;
        IF c_tramo%NOTFOUND THEN v_calc.p_aplic := 0; END IF;
        CLOSE c_tramo;

        -- [REQUISITO 1] Operadores Matemáticos: Cálculo del aporte
        v_calc.m_aporte := ROUND(v_calc.m_base * (v_calc.p_aplic / 100));

        -- Inserción en tabla de detalle
        INSERT INTO DETALLE_APORTE_SBIF (
            RUN_CLIENTE, NOMBRE_CLI, NRO_TARJETA, 
            FECHA_TRANSACCION, TIPO_TRANSACCION, 
            MONTO_TRANSACCION, APORTE_SBIF
        ) VALUES (
            r.v_rut, r.v_nom, r.v_tarj, r.v_fec, r.v_tipo, v_calc.m_base, v_calc.m_aporte
        );

        -- [REQUISITO 2] Estructura de Control: MERGE para actualización masiva
        MERGE INTO RESUMEN_APORTE_SBIF d
        USING (SELECT TO_CHAR(r.v_fec, 'MMYYYY') as f, r.v_tipo as t FROM DUAL) s
        ON (d.MES_ANNO = s.f AND d.TIPO_TRANSACCION = s.t)
        WHEN MATCHED THEN
            UPDATE SET d.MONTO_TOTAL_TRANSACCIONES = d.MONTO_TOTAL_TRANSACCIONES + v_calc.m_base,
                       d.APORTE_TOTAL_ABIF = d.APORTE_TOTAL_ABIF + v_calc.m_aporte
        WHEN NOT MATCHED THEN
            INSERT (MES_ANNO, TIPO_TRANSACCION, MONTO_TOTAL_TRANSACCIONES, APORTE_TOTAL_ABIF)
            VALUES (s.f, s.t, v_calc.m_base, v_calc.m_aporte);

        v_cont := v_cont + 1;
    END LOOP;

    -- [REQUISITO M] Confirmación de integridad de datos (Commit Controlado)
    IF v_cont > 0 AND v_cont = v_total_tab THEN
        COMMIT;
        DBMS_OUTPUT.PUT_LINE('ESTADO: Proceso exitoso. ' || v_cont || ' registros cargados.');
    ELSE
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('ESTADO: No se encontraron registros para procesar.');
    END IF;

EXCEPTION
    WHEN e_monto_bajo THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('ERROR USUARIO: Se intentó procesar un monto inválido.');
    WHEN e_fk_error THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('ERROR INTEGRIDAD: Fallo en llaves foráneas.');
    WHEN OTHERS THEN -- Excepción Predefinida Genérica
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('ERROR INESPERADO: ' || SQLERRM);
END;
/