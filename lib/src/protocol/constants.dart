// See: https://github.com/ClickHouse/ClickHouse/blob/master/src/Core/Protocol.h

const int dbmsMinRevisionWithClientInfo = 54032;
const int dbmsMinRevisionWithServerTimezone = 54058;
const int dbmsMinRevisionWithQuotaKeyInClientInfo = 54060;
const int dbmsMinRevisionWithServerDisplayName = 54372;
const int dbmsMinRevisionWithVersionPatch = 54401;
const int dbmsMinRevisionWithClientWriteInfo = 54420;
const int dbmsMinRevisionWithSettingsSerializedAsStrings = 54429;
const int dbmsMinRevisionWithInterserverSecret = 54441;
const int dbmsMinRevisionWithOpentelemetry = 54442;
const int dbmsMinProtocolVersionWithDistributedDepth = 54448;
const int dbmsMinProtocolVersionWithInitialQueryStartTime = 54449;
const int dbmsMinProtocolVersionWithIncrementalProfileEvents = 54451;
const int dbmsMinRevisionWithParallelReplicas = 54453;
const int dbmsMinRevisionWithCustomSerialization = 54454;
const int dbmsMinProtocolVersionWithAddendum = 54458;
const int dbmsMinProtocolVersionWithQuotaKey = 54458;
const int dbmsMinProtocolVersionWithParameters = 54459;
const int dbmsMinProtocolVersionWithServerQueryTimeInProgress = 54460;
const int dbmsTcpProtocolVersion = dbmsMinProtocolVersionWithServerQueryTimeInProgress;

// Client packet types
const int clientHello = 0;
const int clientQuery = 1;
const int clientData = 2;
const int clientCancel = 3;
const int clientPing = 4;

// Client query kind
const int clientQueryNone = 0;
const int clientQueryInitial = 1;
const int clientQuerySecondary = 2;

// Compression flag for query packet
const int compressEnable = 1;
const int compressDisable = 0;

// Query state
const int stateComplete = 2;

// Server packet types
const int serverHello = 0;
const int serverData = 1;
const int serverException = 2;
const int serverProgress = 3;
const int serverPong = 4;
const int serverEndOfStream = 5;
const int serverProfileInfo = 6;
const int serverTotals = 7;
const int serverExtremes = 8;
const int serverTablesStatus = 9;
const int serverLog = 10;
const int serverTableColumns = 11;
const int serverPartUUIDs = 12;
const int serverReadTaskRequest = 13;
const int serverProfileEvents = 14;
const int serverTreeReadTaskRequest = 15;

// Client identity sent during handshake and queries.
const int clientVersionMajor = 25;
const int clientVersionMinor = 1;
const int clientVersionPatch = 0;
const String clientName = 'clickhouse-dart';
const int clientTcpProtocolVersion = dbmsTcpProtocolVersion;
