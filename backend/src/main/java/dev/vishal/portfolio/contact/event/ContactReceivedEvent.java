package dev.vishal.portfolio.contact.event;

import java.time.Instant;
import java.util.UUID;

import dev.vishal.portfolio.contact.model.ContactMessage;

/**
 * Published to Kafka topic {@value ContactEvents#TOPIC} after a message is stored.
 * Sent as JSON. It carries everything the email needs, so the consumer never has to
 * query the database (producer and consumer stay independent).
 */
public record ContactReceivedEvent(
        UUID id,
        String name,
        String email,
        String message,
        Instant receivedAt
) {

    public static ContactReceivedEvent from(ContactMessage m) {
        return new ContactReceivedEvent(m.id(), m.name(), m.email(), m.message(), m.receivedAt());
    }
}
