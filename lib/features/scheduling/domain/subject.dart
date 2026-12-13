class ReservationSubject {
  const ReservationSubject({required this.id, required this.name});

  final String id;
  final String name;
}

const reservationSubjects = <ReservationSubject>[
  ReservationSubject(id: 'chemistry', name: 'Chemistry'),
  ReservationSubject(id: 'physics', name: 'Physics'),
  ReservationSubject(id: 'biology', name: 'Biology'),
  ReservationSubject(id: 'computer_programming', name: 'Computer Programming'),
  ReservationSubject(id: 'networking', name: 'Networking'),
  ReservationSubject(id: 'electronics', name: 'Electronics'),
  ReservationSubject(id: 'mathematics', name: 'Mathematics'),
  ReservationSubject(id: 'other', name: 'Other'),
];

const reservationOtherSubjectId = 'other';
