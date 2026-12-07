import 'dart:io';

bool isPlatformSocketOrTlsError(Object error) =>
    error is SocketException || error is HandshakeException;
