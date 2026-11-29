package dev.vishal.portfolio.contact.event;

/** Kafka topic names, in one place so producer, consumer and config agree. */
public final class ContactEvents {

    /** New contact messages. Key = message id. */
    public static final String TOPIC = "contact.received";

    /** Dead-letter topic: events whose email still failed after all retries land here. */
    public static final String DEAD_LETTER_TOPIC = TOPIC + ".DLT";

    private ContactEvents() {
    }
}
