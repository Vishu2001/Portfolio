package dev.vishal.portfolio.contact.event;

/**
 * Tells the rest of the system that a contact message arrived.
 * The service depends on this interface, not on Kafka: unit tests use a mock, and when
 * Kafka is switched off (app.kafka.enabled=false) a no-op implementation is used.
 */
public interface ContactEventPublisher {

    /** Must never throw: a broken broker must not fail the visitor's request. */
    void publish(ContactReceivedEvent event);
}
