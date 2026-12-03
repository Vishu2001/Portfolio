package dev.vishal.portfolio.common.config;

import org.apache.kafka.clients.admin.NewTopic;
import org.apache.kafka.common.TopicPartition;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.kafka.config.TopicBuilder;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.kafka.listener.DeadLetterPublishingRecoverer;
import org.springframework.kafka.listener.DefaultErrorHandler;
import org.springframework.util.backoff.FixedBackOff;

import dev.vishal.portfolio.contact.event.ContactEvents;

/**
 * Topics and consumer error handling. Only active when Kafka is switched on.
 * (Serializers and addresses are plain properties in application.properties.)
 */
@Configuration
@ConditionalOnProperty(name = "app.kafka.enabled", havingValue = "true")
public class KafkaConfig {

    /**
     * Created on startup if missing. 3 partitions = up to 3 consumers could share the work.
     * 1 replica because there is a single broker (production clusters use 3).
     */
    @Bean
    NewTopic contactReceivedTopic() {
        return TopicBuilder.name(ContactEvents.TOPIC).partitions(3).replicas(1).build();
    }

    @Bean
    NewTopic contactReceivedDeadLetterTopic() {
        return TopicBuilder.name(ContactEvents.DEAD_LETTER_TOPIC).partitions(3).replicas(1).build();
    }

    /**
     * When the listener throws: retry 3 more times, 2 seconds apart; then publish the event
     * to "contact.received.DLT" (same partition) and move on to the next one.
     * Spring Boot picks this bean up for every @KafkaListener automatically.
     */
    @Bean
    DefaultErrorHandler kafkaErrorHandler(KafkaTemplate<Object, Object> template) {
        // Send failures to OUR dead-letter topic, same partition as the original record.
        // (Without a resolver, Spring Kafka 4 defaults to "<topic>-dlt", a different topic.)
        var recoverer = new DeadLetterPublishingRecoverer(template,
                (record, ex) -> new TopicPartition(ContactEvents.DEAD_LETTER_TOPIC, record.partition()));
        return new DefaultErrorHandler(recoverer, new FixedBackOff(2_000L, 3));
    }
}
