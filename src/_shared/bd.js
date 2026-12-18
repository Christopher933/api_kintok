const mysql = require('mysql2/promise');

const dbPort = Number(process.env.DB_PORT || 3306);

const createPool = mysql.createPool({
    host: process.env.HOST,
    port: Number.isNaN(dbPort) ? 3306 : dbPort,
    user: process.env.USER_DB,
    database: process.env.DB,
    password: process.env.PASS_DB,
    waitForConnections: true,
    connectionLimit: 10,
    maxIdle: 10, // max idle connections, the default value is the same as `connectionLimit`
    idleTimeout: 60000, // idle connections timeout, in milliseconds, the default value 60000
    queueLimit: 0,
    enableKeepAlive: true,
    keepAliveInitialDelay: 0,
    // Columnas DATE (vencimientos, inicio/fin de renta) salen como 'YYYY-MM-DD'.
    // Como Date, el servidor (UTC) las serializaba a medianoche UTC y el admin en
    // Tijuana las mostraba un dia antes (01/09 se veia 31/08).
    dateStrings: ['DATE'],
});

exports.pool = createPool;
