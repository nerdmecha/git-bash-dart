class TodoException implements Exception {
  final String message;
  TodoException(this.message);

  @override
  String toString() => message;
}

class TodoConflictException extends TodoException {
  TodoConflictException()
    : super('다른 화면에서 데이터가 변경되었거나 저장 중입니다. 최신 목록을 다시 불러온 뒤 다시 시도하세요.');
}

class StorageRecoveryException extends TodoException {
  StorageRecoveryException(String path)
    : super(
        '저장 복구를 완료하지 못했습니다. 다른 프로그램에서 파일을 닫고 다시 시도하세요. '
        '복구 기록을 삭제하거나 CSV를 수정하지 마세요: $path',
      );
}
