package dev.vishal.portfolio.contact.event;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

/** Used when Kafka is switched off (app.kafka.enabled=false, e.g. on AWS for now). */
@Component
@ConditionalOnProperty(name = "app.kafka.enabled", havingValue = "false", matchIfMissing = true)
public class NoopContactEventPublisher implements ContactEventPublisher {

    @Override
    public void publish(ContactReceivedEvent event) {
        // Intentionally nothing: the message is already stored in MySQL.
    }
}
