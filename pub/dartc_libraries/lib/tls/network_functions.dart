part of 'tls.dart';

// The functions of Network.framework and what belongs to it. They come from the
// library when they are first used, so that other programs do not load it.

final _process = DynamicLibrary.process();

int _addressIn(DynamicLibrary library, String name) =>
    library.lookup<Void>(name).address;

final _networkRelease = _network
    .lookupFunction<Void Function(IntPtr), void Function(int)>('nw_release');
final _endpointCreate = _network
    .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
      'nw_endpoint_create_host',
    );
final _parametersCreate = _network
    .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
      'nw_parameters_create_secure_udp',
    );
final _parametersSetInterface = _network
    .lookupFunction<Void Function(IntPtr, Int32), void Function(int, int)>(
      'nw_parameters_set_required_interface_type',
    );
final _parametersStack = _network
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'nw_parameters_copy_default_protocol_stack',
    );
final _stackPrepend = _network
    .lookupFunction<Void Function(IntPtr, IntPtr), void Function(int, int)>(
      'nw_protocol_stack_prepend_application_protocol',
    );
final _framerDefine = _network
    .lookupFunction<
      IntPtr Function(IntPtr, Int32, IntPtr),
      int Function(int, int, int)
    >('nw_framer_create_definition');
final _framerOptions = _network
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'nw_framer_create_options',
    );
final _framerRun = _network
    .lookupFunction<Void Function(IntPtr, IntPtr), void Function(int, int)>(
      'nw_framer_async',
    );
final _tlsOptions = _network.lookupFunction<IntPtr Function(), int Function()>(
  'nw_tls_create_options',
);
final _tlsSecurity = _network
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'nw_tls_copy_sec_protocol_options',
    );
final _tlsDefinition = _network
    .lookupFunction<IntPtr Function(), int Function()>(
      'nw_protocol_copy_tls_definition',
    );
final _tlsResult = _network
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'nw_tls_copy_sec_protocol_metadata',
    );
final _connectionCreate = _network
    .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
      'nw_connection_create',
    );
final _connectionSetQueue = _network
    .lookupFunction<Void Function(IntPtr, IntPtr), void Function(int, int)>(
      'nw_connection_set_queue',
    );
final _connectionSetState = _network
    .lookupFunction<Void Function(IntPtr, IntPtr), void Function(int, int)>(
      'nw_connection_set_state_changed_handler',
    );
final _connectionStart = _network
    .lookupFunction<Void Function(IntPtr), void Function(int)>(
      'nw_connection_start',
    );
final _connectionCancel = _network
    .lookupFunction<Void Function(IntPtr), void Function(int)>(
      'nw_connection_cancel',
    );
final _connectionMetadata = _network
    .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
      'nw_connection_copy_protocol_metadata',
    );
final _connectionReceive = _network
    .lookupFunction<
      Void Function(IntPtr, Int32, Int32, IntPtr),
      void Function(int, int, int, int)
    >('nw_connection_receive');
final _connectionSend = _network
    .lookupFunction<
      Void Function(IntPtr, IntPtr, IntPtr, Uint8, IntPtr),
      void Function(int, int, int, int, int)
    >('nw_connection_send');
final _tlsSetLeastVersion = _security
    .lookupFunction<Void Function(IntPtr, Uint16), void Function(int, int)>(
      'sec_protocol_options_set_min_tls_protocol_version',
    );
final _tlsSetHost = _security
    .lookupFunction<Void Function(IntPtr, IntPtr), void Function(int, int)>(
      'sec_protocol_options_set_tls_server_name',
    );
final _tlsAddProtocol = _security
    .lookupFunction<Void Function(IntPtr, IntPtr), void Function(int, int)>(
      'sec_protocol_options_add_tls_application_protocol',
    );
final _tlsSetIdentity = _security
    .lookupFunction<Void Function(IntPtr, IntPtr), void Function(int, int)>(
      'sec_protocol_options_set_local_identity',
    );
final _tlsSetResumption = _security
    .lookupFunction<Void Function(IntPtr, Uint8), void Function(int, int)>(
      'sec_protocol_options_set_tls_resumption_enabled',
    );
final _tlsSetRenegotiation = _security
    .lookupFunction<Void Function(IntPtr, Uint8), void Function(int, int)>(
      'sec_protocol_options_set_tls_renegotiation_enabled',
    );
final _tlsSetJudge = _security
    .lookupFunction<
      Void Function(IntPtr, IntPtr, IntPtr),
      void Function(int, int, int)
    >('sec_protocol_options_set_verify_block');
final _tlsProtocol = _security
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'sec_protocol_metadata_get_negotiated_protocol',
    );
final _securityRelease = _security
    .lookupFunction<Void Function(IntPtr), void Function(int)>('sec_release');
final _securityTrust = _security
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'sec_trust_copy_ref',
    );
final _securityIdentity = _security
    .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
      'sec_identity_create_with_certificates',
    );
final _queueCreate = _process
    .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
      'dispatch_queue_create',
    );
final _dispatchRelease = _process
    .lookupFunction<Void Function(IntPtr), void Function(int)>(
      'dispatch_release',
    );
final _dataCreate = _process
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr, IntPtr),
      int Function(int, int, int, int)
    >('dispatch_data_create');
final _dataMap = _process
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr),
      int Function(int, int, int)
    >('dispatch_data_create_map');
final _blockRelease = _process
    .lookupFunction<Void Function(IntPtr), void Function(int)>(
      '_Block_release',
    );
